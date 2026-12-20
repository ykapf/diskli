import Foundation
import Darwin

/// One file or folder in the scanned tree. All fields are guarded by the owning Scan's lock.
final class Node {
    let name: String
    let isDir: Bool
    var size: Int64 = 0
    var children: [Node] = []
    unowned(unsafe) var parent: Node?
    var unreadable = false
    var isGroup = false

    init(name: String, isDir: Bool, parent: Node?) {
        self.name = name
        self.isDir = isDir
        self.parent = parent
    }

    func isInside(_ other: Node) -> Bool {
        var n: Node? = self
        while let x = n { if x === other { return true }; n = x.parent }
        return false
    }
}

final class Scan {
    let rootPath: String
    let displayName: String
    let root: Node
    let lock = NSLock()

    // Guarded by lock
    private(set) var files = 0
    private(set) var unreadable = 0
    private(set) var finished = false
    private(set) var duration: TimeInterval = 0
    private var cancelled = false

    /// Folders to leave out (macOS-protected ones when Diskli has no Full Disk Access,
    /// so it doesn't trigger a permission pop-up for each of them).
    var skipPaths: Set<String> = []

    init(path: String, displayName: String? = nil) {
        rootPath = path
        let name = displayName ?? (path == NSHomeDirectory() ? "Home" : (path as NSString).lastPathComponent)
        self.displayName = name
        root = Node(name: name, isDir: true, parent: nil)
    }

    func start(completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            self.run()
            DispatchQueue.main.async(execute: completion)
        }
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    /// Full path of a node. Call with the lock held.
    func path(of node: Node) -> String {
        var parts: [String] = []
        var n: Node? = node
        while let x = n, x !== root { parts.append(x.name); n = x.parent }
        var p = rootPath as NSString
        for part in parts.reversed() { p = p.appendingPathComponent(part) as NSString }
        return p as String
    }

    /// Remove a node from the tree (after it was moved to the Bin). Call with the lock held.
    func remove(_ node: Node) {
        guard let parent = node.parent else { return }
        parent.children.removeAll { $0 === node }
        var p: Node? = parent
        while let x = p { x.size -= node.size; p = x.parent }
    }

    private func add(_ size: Int64, from node: Node) {
        var p: Node? = node
        while let x = p { x.size += size; p = x.parent }
    }

    func run() {
        let started = Date()
        guard let cPath = strdup(rootPath) else { return }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
            lock.lock(); finished = true; lock.unlock()
            return
        }
        defer { fts_close(fts) }

        let nameOffset = MemoryLayout<FTSENT>.offset(of: \FTSENT.fts_name)!
        var stack: [Node] = []
        var seenLinks = Set<UInt64>()
        var count = 0

        lock.lock()
        while let ent = fts_read(fts) {
            if cancelled { break }
            let info = Int32(ent.pointee.fts_info)
            let level = Int(ent.pointee.fts_level)

            if level == 0 {
                if info == FTS_D {
                    stack = [root]
                    if let st = ent.pointee.fts_statp { add(Int64(st.pointee.st_blocks) * 512, from: root) }
                } else if info == FTS_DNR {
                    root.unreadable = true; unreadable += 1
                }
                continue
            }

            if stack.count > level { stack.removeLast(stack.count - level) }
            guard stack.count == level, let parent = stack.last else { continue }

            let namePtr = UnsafeRawPointer(ent).advanced(by: nameOffset).assumingMemoryBound(to: CChar.self)
            let name = String(cString: namePtr)

            switch info {
            case FTS_D:
                let node = Node(name: name, isDir: true, parent: parent)
                parent.children.append(node)
                if !skipPaths.isEmpty, let cp = ent.pointee.fts_path, skipPaths.contains(String(cString: cp)) {
                    node.unreadable = true
                    unreadable += 1
                    fts_set(fts, ent, FTS_SKIP)
                    break
                }
                stack.append(node)
                if let st = ent.pointee.fts_statp { add(Int64(st.pointee.st_blocks) * 512, from: node) }
            case FTS_DP:
                break
            case FTS_DNR, FTS_ERR:
                if let last = parent.children.last, last.isDir, last.name == name {
                    last.unreadable = true
                } else {
                    let node = Node(name: name, isDir: true, parent: parent)
                    node.unreadable = true
                    parent.children.append(node)
                }
                unreadable += 1
            case FTS_NS, FTS_DC:
                break
            default:
                guard let stp = ent.pointee.fts_statp else { break }
                let st = stp.pointee
                if st.st_nlink > 1 && (st.st_mode & S_IFMT) == S_IFREG {
                    if !seenLinks.insert(UInt64(st.st_ino)).inserted { break }
                }
                let size = Int64(st.st_blocks) * 512
                let node = Node(name: name, isDir: false, parent: parent)
                parent.children.append(node)
                add(size, from: node)
                files += 1
            }

            count += 1
            if count % 4000 == 0 {
                lock.unlock()
                usleep(300)
                lock.lock()
            }
        }
        finished = true
        duration = Date().timeIntervalSince(started)
        lock.unlock()
    }
}

func formatSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

enum Access {
    /// True when Diskli has Full Disk Access. Reading the system privacy database needs it,
    /// and trying never shows a pop-up.
    static var hasFullDiskAccess: Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return false
    }

    /// Places macOS guards with a permission pop-up. Skipped when there's no Full Disk Access.
    static var protectedPaths: Set<String> {
        let home = NSHomeDirectory()
        let rel = ["Desktop", "Documents", "Downloads",
                   "Library/Mobile Documents", "Library/CloudStorage", "Library/Containers", "Library/Group Containers",
                   "Library/Daemon Containers", "Library/Mail", "Library/Messages", "Library/Safari", "Library/Calendars",
                   "Library/Reminders", "Library/Cookies", "Library/HomeKit", "Library/IdentityServices", "Library/Sharing",
                   "Library/Biome", "Library/DoNotDisturb", "Library/Accounts", "Library/Suggestions", "Library/Trial",
                   "Library/Autosave Information", "Library/PersonalizationPortrait", "Library/Metadata/CoreSpotlight",
                   "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
                   "Library/Application Support/CallHistoryTransactions", "Library/Application Support/com.apple.TCC",
                   "Library/Application Support/Knowledge", "Library/Application Support/FileProvider",
                   "Library/Application Support/MobileSync", "Library/Application Support/com.apple.sharedfilelist",
                   ".Trash"]
        var out = Set<String>()
        for r in rel {
            let p = (home as NSString).appendingPathComponent(r)
            out.insert(p)
            out.insert("/System/Volumes/Data" + p)
        }
        return out
    }
}
