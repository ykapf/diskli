import AppKit
import SwiftUI

let wholeMacPath = "/System/Volumes/Data"

struct Location: Identifiable, Hashable {
    let title: String
    let path: String
    let symbol: String
    let tint: Color
    var id: String { path }
}

enum SidebarItem: Hashable {
    case location(String)
    case everything
    case kind(FileKind)
}

@MainActor
final class Model: ObservableObject {
    static let hint = "Hover over a block to see what it is · Double-click a folder to go inside · ⌫ goes back · Right-click to show in Finder or move to Bin"

    let map = TreemapView()
    private(set) var scan: Scan?
    private var timer: Timer?

    @Published var selection: SidebarItem? = .location(NSHomeDirectory())
    @Published var locations: [Location] = []
    @Published var rootPath = NSHomeDirectory()
    @Published var title = "Home"
    @Published var subtitle = ""
    @Published var canGoUp = false
    @Published var hoverText = Model.hint

    @Published var files = 0
    @Published var totalSize: Int64 = 0
    @Published var finished = false
    @Published var duration: TimeInterval = 0
    @Published var locked = 0
    @Published var kindSizes: [FileKind: Int64] = [:]
    @Published var diskTotal: Int64 = 0
    @Published var diskFree: Int64 = 0
    @Published var highlight: FileKind? { didSet { map.highlight = highlight } }

    /// Full Disk Access state
    @Published var hasFullAccess = Access.hasFullDiskAccess
    @Published var showAccessSetup = false
    private var accessTimer: Timer?
    private static let skippedSetupKey = "skippedAccessSetup"

    static let categoryKinds: [FileKind] = [.video, .image, .audio, .archive, .document, .code, .other]

    init() {
        map.onHover = { [weak self] s in self?.hoverText = s }
        map.onZoomChanged = { [weak self] in self?.updateTitle() }
        map.onTreeChanged = { [weak self] in self?.refreshStats() }
        reloadLocations()
        if hasFullAccess || UserDefaults.standard.bool(forKey: Model.skippedSetupKey) {
            start(path: NSHomeDirectory())
        } else {
            showAccessSetup = true
            watchForAccess()
        }
    }

    // MARK: Full Disk Access

    /// Checks every second whether access was switched on, and rescans as soon as it is.
    func watchForAccess() {
        accessTimer?.invalidate()
        accessTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                guard Access.hasFullDiskAccess else { return }
                t.invalidate()
                self.hasFullAccess = true
                self.showAccessSetup = false
                self.start(path: self.rootPath)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func skipAccessSetup() {
        UserDefaults.standard.set(true, forKey: Model.skippedSetupKey)
        showAccessSetup = false
        start(path: rootPath)
    }

    func showAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    var isVolume: Bool {
        rootPath == wholeMacPath || rootPath.hasPrefix("/Volumes/") && (rootPath as NSString).pathComponents.count == 3
    }

    func reloadLocations() {
        var l = [Location(title: "Home folder", path: NSHomeDirectory(), symbol: "house.fill", tint: .blue),
                 Location(title: "Macintosh HD", path: wholeMacPath, symbol: "internaldrive.fill", tint: .gray)]
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        for v in vols where v.path.hasPrefix("/Volumes/") {
            l.append(Location(title: v.lastPathComponent, path: v.path, symbol: "externaldrive.fill", tint: .orange))
        }
        if !l.contains(where: { $0.path == rootPath }) {
            l.append(Location(title: (rootPath as NSString).lastPathComponent, path: rootPath, symbol: "folder.fill", tint: .cyan))
        }
        locations = l
    }

    // MARK: Scanning

    func start(path: String) {
        scan?.cancel()
        timer?.invalidate()
        rootPath = path
        highlight = nil
        let s = Scan(path: path, displayName: path == wholeMacPath ? "Macintosh HD" : nil)
        hasFullAccess = Access.hasFullDiskAccess
        if !hasFullAccess { s.skipPaths = Access.protectedPaths }
        scan = s
        map.scan = s
        hoverText = Model.hint
        reloadLocations()
        updateTitle()
        refreshStats()
        s.start { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.scan === s else { return }
                self.timer?.invalidate()
                self.map.relayout()
                self.refreshStats()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.map.relayout()
                self?.refreshStats()
            }
        }
    }

    func rescan() { start(path: rootPath) }

    func refreshStats() {
        guard let s = scan else { return }
        var sizes: [FileKind: Int64] = [:]
        s.lock.lock()
        files = s.files
        totalSize = s.root.size
        finished = s.finished
        duration = s.duration
        locked = s.unreadable
        var stack = [s.root]
        while let n = stack.popLast() {
            for c in n.children {
                if c.isDir && !(c.name as NSString).pathExtension.lowercased().elementsEqual("app") {
                    stack.append(c)
                } else if c.isDir {
                    sizes[.archive, default: 0] += c.size
                } else {
                    sizes[FileKind.of(name: c.name, isDir: false), default: 0] += c.size
                }
            }
        }
        s.lock.unlock()
        kindSizes = sizes
        if let v = try? URL(fileURLWithPath: rootPath).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            diskTotal = Int64(v.volumeTotalCapacity ?? 0)
            diskFree = v.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }

    func updateTitle() {
        guard let s = scan else { return }
        s.lock.lock()
        let z = map.zoom ?? s.root
        let atTop = z === s.root
        let name = atTop ? s.displayName : z.name
        var p = atTop ? s.rootPath : s.path(of: z)
        s.lock.unlock()
        if s.rootPath == wholeMacPath {
            p = "Macintosh HD" + p.dropFirst(wholeMacPath.count)
        } else {
            p = (p as NSString).abbreviatingWithTildeInPath
        }
        title = name
        subtitle = p
        canGoUp = !atTop
    }

    // MARK: Actions

    func goUp() { map.goUp() }
    func goTop() { map.goHome() }

    func select(_ item: SidebarItem?) {
        switch item {
        case .location(let p):
            highlight = nil
            if p != rootPath { start(path: p) }
        case .everything:
            highlight = nil
        case .kind(let k):
            highlight = k
        case nil:
            break
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Scan"
        panel.message = "Pick a folder or drive to map"
        if panel.runModal() == .OK, let url = panel.url {
            start(path: url.path)
            selection = .location(url.path)
        }
    }

    func openFullDiskAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        watchForAccess()
    }
}
