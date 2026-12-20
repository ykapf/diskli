import AppKit
import SwiftUI

@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot") {
            MainActor.assumeIsolated { runSnapshot(Array(args[(i + 1)...])) }
            exit(0)
        }
        if let i = args.firstIndex(of: "--ui-snapshot"), i + 1 < args.count {
            MainActor.assumeIsolated { runUISnapshot(out: args[i + 1], dark: args.contains("--light") == false) }
            return
        }
        DiskliApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct DiskliApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window("Diskli", id: "main") {
            ContentView(m: model)
                .frame(minWidth: 920, minHeight: 620)
        }
        .defaultSize(width: 1320, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Folder…") { model.chooseFolder() }.keyboardShortcut("o")
                Button("Rescan") { model.rescan() }.keyboardShortcut("r")
            }
            CommandMenu("Go") {
                Button("Back") { model.goUp() }.keyboardShortcut("[", modifiers: .command)
                Button("Top Level") { model.goTop() }.keyboardShortcut(.upArrow, modifiers: [.command, .shift])
            }
        }
    }
}

// MARK: Layout

struct ContentView: View {
    @ObservedObject var m: Model

    var body: some View {
        NavigationSplitView {
            Sidebar(m: m)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            VStack(spacing: 16) {
                SummaryCard(m: m)
                MapCard(m: m)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .sheet(isPresented: $m.showAccessSetup) {
                AccessSetupView(m: m).interactiveDismissDisabled()
            }
            .navigationTitle(m.title)
            .navigationSubtitle(m.subtitle)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button { m.goUp() } label: { Label("Back", systemImage: "chevron.left") }
                        .disabled(!m.canGoUp)
                        .help("Back up a folder (⌫)")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !m.finished {
                        ProgressView().controlSize(.small)
                    }
                    Button { m.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                        .help("Scan again (⌘R)")
                }
            }
        }
    }
}

// MARK: Sidebar

struct IconTile: View {
    let symbol: String
    let tint: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(tint.gradient))
            .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    let tint: Color
    var detail: String? = nil
    var body: some View {
        HStack(spacing: 9) {
            IconTile(symbol: symbol, tint: tint)
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            if let detail {
                Text(detail)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct Sidebar: View {
    @ObservedObject var m: Model

    var body: some View {
        List(selection: $m.selection) {
            Section("Locations") {
                ForEach(m.locations) { l in
                    SidebarRow(title: l.title, symbol: l.symbol, tint: l.tint)
                        .tag(SidebarItem.location(l.path))
                }
                Button { m.chooseFolder() } label: {
                    SidebarRow(title: "Choose Folder…", symbol: "plus", tint: .gray)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Section("Highlight") {
                SidebarRow(title: "Everything", symbol: "square.grid.2x2.fill", tint: .gray,
                           detail: m.totalSize > 0 ? formatSize(m.totalSize) : nil)
                    .tag(SidebarItem.everything)
                ForEach(Model.categoryKinds, id: \.self) { k in
                    SidebarRow(title: k.title, symbol: k.symbol, tint: Color(nsColor: k.color),
                               detail: formatSize(m.kindSizes[k] ?? 0))
                        .tag(SidebarItem.kind(k))
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: m.selection) { _, new in m.select(new) }
    }
}

// MARK: Cards

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.fill.quaternary))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }
}

struct Segment: Identifiable {
    let id: String
    let title: String
    let bytes: Int64
    let color: Color
    var isFree = false
}

struct SummaryCard: View {
    @ObservedObject var m: Model

    private var segments: [Segment] {
        var s = Model.categoryKinds.compactMap { k -> Segment? in
            let b = m.kindSizes[k] ?? 0
            return b > 0 ? Segment(id: k.title, title: k.title, bytes: b, color: Color(nsColor: k.color)) : nil
        }
        if m.isVolume && m.finished && m.diskTotal > 0 {
            let used = m.diskTotal - m.diskFree
            let rest = used - m.totalSize
            if rest > 0 { s.append(Segment(id: "sys", title: "System & hidden", bytes: rest, color: Color(nsColor: .systemGray).opacity(0.75))) }
            s.append(Segment(id: "free", title: "Free", bytes: m.diskFree, color: Color.primary.opacity(0.1), isFree: true))
        }
        return s
    }

    private var scale: Int64 {
        m.isVolume && m.finished && m.diskTotal > 0 ? m.diskTotal : max(m.totalSize, 1)
    }

    private var rightText: String {
        let nf = NumberFormatter(); nf.numberStyle = .decimal
        let n = nf.string(from: NSNumber(value: m.files)) ?? "\(m.files)"
        if !m.finished { return "Scanning…  \(n) files · \(formatSize(m.totalSize))" }
        if m.isVolume && m.diskTotal > 0 {
            return "\(formatSize(m.diskTotal - m.diskFree)) of \(formatSize(m.diskTotal)) used"
        }
        return "\(formatSize(m.totalSize)) in \(n) files"
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(m.scan?.displayName ?? "")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(rightText)
                        .font(.system(size: 14).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                StorageBar(segments: segments, scale: scale)
                    .frame(height: 26)
                HStack(spacing: 14) {
                    ForEach(segments.filter { !$0.isFree }) { s in
                        HStack(spacing: 5) {
                            Circle().fill(s.color).frame(width: 9, height: 9)
                            Text(s.title).foregroundStyle(.secondary)
                        }
                    }
                    if !m.isVolume && m.finished && m.diskFree > 0 {
                        Spacer()
                        Text("\(formatSize(m.diskFree)) free on disk").foregroundStyle(.tertiary)
                    }
                }
                .font(.callout)
                .lineLimit(1)
            }
            .padding(16)
        }
    }
}

struct StorageBar: View {
    let segments: [Segment]
    let scale: Int64

    var body: some View {
        GeometryReader { geo in
            let gaps = CGFloat(max(segments.count - 1, 0)) * 1.5
            let usable = max(geo.size.width - gaps, 0)
            HStack(spacing: 1.5) {
                ForEach(segments) { s in
                    let w = max(usable * CGFloat(Double(s.bytes) / Double(max(scale, 1))), 2)
                    ZStack {
                        Rectangle().fill(s.color)
                        if s.isFree && w > 90 {
                            Text(formatSize(s.bytes))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.primary.opacity(0.85))
                        }
                    }
                    .frame(width: w)
                    .help("\(s.title): \(formatSize(s.bytes))")
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .animation(.easeOut(duration: 0.35), value: segments.map(\.bytes))
        }
    }
}

struct TreemapRepresentable: NSViewRepresentable {
    let view: TreemapView
    func makeNSView(context: Context) -> TreemapView { view }
    func updateNSView(_ nsView: TreemapView, context: Context) {}
}

struct MapCard: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(spacing: 0) {
                TreemapRepresentable(view: m.map)
                HStack(spacing: 10) {
                    Image(systemName: "cursorarrow.rays")
                        .foregroundStyle(.tertiary)
                    Text(m.hoverText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if !m.hasFullAccess {
                        Button("Unlock everything…") { m.showAccessSetup = true; m.watchForAccess() }
                            .controlSize(.small)
                            .help("Some folders are left out until Diskli has Full Disk Access.")
                    } else if m.finished && m.locked > 0 {
                        Button("\(m.locked) folders locked") { m.openFullDiskAccess() }
                            .controlSize(.small)
                            .help("macOS keeps some folders locked. Turn on Diskli under Full Disk Access, then reopen it.")
                    }
                }
                .font(.callout)
                .padding(.horizontal, 6)
                .padding(.top, 10)
        }
    }
}

// MARK: Full Disk Access setup

struct AccessSetupView: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            VStack(spacing: 6) {
                Text("Let Diskli see your whole disk")
                    .font(.title2.weight(.semibold))
                Text("macOS asks about each protected folder one at a time. Turn on one switch instead, and Diskli can measure everything without asking again.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                step(1, "Click **Open Settings** below.")
                step(2, "Turn on **Diskli** in the Full Disk Access list.")
                step(3, "Not in the list? Click **Show Diskli in Finder** and drag it into the list.")
                step(4, "That's it. Diskli notices and starts scanning on its own.")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.fill.quaternary))

            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for access…").foregroundStyle(.secondary)
            }
            .font(.callout)

            HStack {
                Button("Scan without it") { m.skipAccessSetup() }
                    .help("Diskli will leave out Desktop, Documents, Downloads, Mail, Messages and other apps' data.")
                Spacer()
                Button("Show Diskli in Finder") { m.showAppInFinder() }
                Button("Open Settings") { m.openFullDiskAccess() }
                    .keyboardShortcut(.defaultAction)
            }
            Text("Diskli only reads file sizes. Nothing leaves your Mac.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(28)
        .frame(width: 520)
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor))
            Text(text)
        }
    }
}

// MARK: Test helpers

/// Diskli --snapshot <folder> <out.png> [w h [child]] — renders only the map.
@MainActor
func runSnapshot(_ a: [String]) {
    guard a.count >= 2 else { print("usage: --snapshot <folder> <out.png> [w h]"); return }
    let w = a.count > 2 ? Double(a[2]) ?? 1400 : 1400
    let h = a.count > 3 ? Double(a[3]) ?? 860 : 860
    _ = NSApplication.shared
    let s = Scan(path: a[0], displayName: a[0] == wholeMacPath ? "Macintosh HD" : nil)
    s.run()
    print("files=\(s.files) size=\(s.root.size) locked=\(s.unreadable) time=\(String(format: "%.2f", s.duration))s")
    let v = TreemapView(frame: NSRect(x: 0, y: 0, width: w, height: h))
    v.appearance = NSAppearance(named: a.contains("--light") ? .aqua : .darkAqua)
    v.snapshotBackground = a.contains("--light") ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.17, alpha: 1)
    v.scan = s
    if let zi = a.firstIndex(of: "--zoom"), zi + 1 < a.count {
        var node: Node? = s.root
        for part in a[zi + 1].split(separator: "/") { node = node?.children.first { $0.name == part } }
        if let node { v.zoom(into: node) }
    }
    if a.contains("--expand") { v.expandBiggestForTesting(3) }
    if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[1]))
        print("wrote \(a[1])")
    }
}

/// Diskli --ui-snapshot <out.png> [--light] — renders the whole window off-screen once the scan finishes.
@MainActor
func runUISnapshot(out: String, dark: Bool) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let model = Model()
    let host = NSHostingView(rootView: ContentView(m: model).frame(width: 1320, height: 860))
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1320, height: 860), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    win.contentView = host
    win.orderFrontRegardless()
    func check() {
        if model.finished {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                let v = win.contentView!
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                    print("wrote \(out)")
                }
                exit(0)
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { check() }
        }
    }
    check()
    app.run()
}
