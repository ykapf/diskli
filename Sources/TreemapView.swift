import AppKit

struct Tile {
    let node: Node
    let rect: CGRect
    let depth: Int
    let name: String
    let size: Int64
    let isDir: Bool
    let isGroup: Bool
    let unreadable: Bool
    let header: Bool       // folder drawn open, with its contents inside
    let style: TileStyle
    let kind: FileKind
}

enum TileStyle {
    case root    // the folder you're in: the background
    case card    // a top-level folder: a solid card with its name
    case label   // a second-level folder: just its name, no box
    case flat    // a deeper folder: invisible, its files sit directly on the card
    case leaf    // a file, or a folder too small to open
}

final class TreemapView: NSView {
    var scan: Scan? {
        didSet { zoom = scan?.root; selected = nil; kindMemo = [:]; expanded = []; relayout() }
    }
    private(set) var zoom: Node?
    /// When set, everything that isn't this kind is dimmed.
    var snapshotBackground: NSColor?
    var highlight: FileKind? { didSet { if highlight != oldValue { cache = nil; needsDisplay = true } } }
    private var tiles: [Tile] = []
    private var hovered: Int?
    private var selected: Node?
    private var tracking: NSTrackingArea?

    var onHover: ((String) -> Void)?
    var onZoomChanged: (() -> Void)?
    var onTreeChanged: (() -> Void)?

    private let headerH: CGFloat = 21
    private let stripH: CGFloat = 20

    /// The folders above the one you're zoomed into, drawn as thin bars across the top.
    private struct Strip { let node: Node; let rect: CGRect; let name: String; let size: Int64; let isCurrent: Bool }
    private var strips: [Strip] = []

    /// Floating label next to the cursor
    private var tip: NSAttributedString?
    private var tipRect: CGRect?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    // MARK: Layout

    func relayout() {
        guard let scan, let zoom, bounds.width > 10, bounds.height > 10 else {
            tiles = []; needsDisplay = true; return
        }
        var out: [Tile] = []
        out.reserveCapacity(4000)
        scan.lock.lock()
        if !scan.finished { kindMemo = [:] }
        var chain: [Node] = []
        if zoom !== scan.root {
            var n: Node? = zoom
            while let x = n { chain.insert(x, at: 0); n = x.parent }
            if chain.count > 5 { chain = Array(chain.suffix(5)) }
        }
        var st: [Strip] = []
        for (i, n) in chain.enumerated() {
            let inset = CGFloat(i) * 3
            st.append(Strip(node: n, rect: CGRect(x: bounds.minX + inset, y: bounds.minY + CGFloat(i) * stripH,
                                                  width: bounds.width - inset * 2, height: stripH),
                            name: n === scan.root ? scan.displayName : n.name, size: n.size, isCurrent: n === zoom))
        }
        strips = st
        let top = CGFloat(chain.count) * stripH + (chain.isEmpty ? 0 : 4)
        let inset = CGFloat(max(chain.count - 1, 0)) * 3
        let mapRect = CGRect(x: bounds.minX + inset, y: bounds.minY + top, width: bounds.width - inset * 2, height: bounds.height - top)
        lay(zoom, mapRect, depth: 0, isRoot: zoom === scan.root, out: &out)
        scan.lock.unlock()
        tiles = out
        cache = nil
        if let w = window {
            let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
            hovered = bounds.contains(p) ? tileIndex(at: p) : nil
        }
        needsDisplay = true
    }

    /// Folders the user opened up in place with a single click.
    private var expanded: Set<ObjectIdentifier> = []
    private var lastClickedFolder: Node?

    /// Bytes per kind inside a folder, cached once the scan is done.
    private var kindMemo: [ObjectIdentifier: [FileKind: Int64]] = [:]

    private func kindSizes(_ node: Node) -> [FileKind: Int64] {
        if let m = kindMemo[ObjectIdentifier(node)] { return m }
        var out: [FileKind: Int64] = [:]
        for c in node.children {
            if c.isDir && (c.name as NSString).pathExtension.lowercased() != "app" {
                for (k, v) in kindSizes(c) { out[k, default: 0] += v }
            } else {
                out[FileKind.of(name: c.name, isDir: c.isDir), default: 0] += c.size
            }
        }
        kindMemo[ObjectIdentifier(node)] = out
        return out
    }

    private func kindFor(_ node: Node, style: TileStyle) -> FileKind {
        if node.isGroup { return .group }
        if node.unreadable { return .locked }
        return FileKind.of(name: node.name, isDir: node.isDir)
    }

    private func lay(_ node: Node, _ rect: CGRect, depth: Int, isRoot: Bool, out: inout [Tile]) {
        let openable = node.isDir && !node.children.isEmpty
        var style: TileStyle = .leaf
        if openable {
            switch depth {
            case 0: style = .root
            case 1: style = rect.width >= 44 && rect.height >= headerH + 22 ? .card : (rect.width >= 12 && rect.height >= 12 ? .flat : .leaf)
            case 2: style = rect.width >= 140 && rect.height >= 70 ? .label : (rect.width >= 12 && rect.height >= 12 ? .flat : .leaf)
            case 3: style = rect.width >= 200 && rect.height >= 150 ? .flat : .leaf
            default: style = .leaf
            }
            if depth > 0, style == .leaf || style == .flat, expanded.contains(ObjectIdentifier(node)) {
                style = rect.width >= 80 && rect.height >= 44 ? .label : (rect.width >= 12 && rect.height >= 12 ? .flat : .leaf)
            }
        }
        out.append(Tile(node: node, rect: rect, depth: depth,
                        name: isRoot ? (scan?.displayName ?? node.name) : node.name,
                        size: node.size, isDir: node.isDir, isGroup: node.isGroup,
                        unreadable: node.unreadable, header: style == .card || style == .label, style: style,
                        kind: kindFor(node, style: style)))
        let inner: CGRect
        switch style {
        case .leaf: return
        case .root: inner = rect
        case .card: inner = CGRect(x: rect.minX + 5, y: rect.minY + headerH, width: rect.width - 10, height: rect.height - headerH - 5)
        case .label:
            inner = expanded.contains(ObjectIdentifier(node))
                ? CGRect(x: rect.minX + 3, y: rect.minY + 17, width: rect.width - 6, height: rect.height - 20)
                : CGRect(x: rect.minX + 2, y: rect.minY + 16, width: rect.width - 4, height: rect.height - 18)
        case .flat: inner = rect
        }
        guard inner.width > 4, inner.height > 4 else { return }

        let kids = node.children.filter { $0.size > 0 }
        let total = kids.reduce(Int64(0)) { $0 + $1.size }
        guard total > 0 else { return }
        let area = Double(inner.width * inner.height)

        var items: [(Node, Double)] = []
        var rest: Int64 = 0, restCount = 0
        for k in kids {
            let a = Double(k.size) / Double(total) * area
            if a >= 320 { items.append((k, a)) } else { rest += k.size; restCount += 1 }
        }
        if rest > 0 {
            let g = Node(name: restCount == 1 ? "1 small item" : "\(restCount) small items", isDir: false, parent: node)
            g.size = rest
            g.isGroup = true
            items.append((g, Double(rest) / Double(total) * area))
        }
        items.sort { $0.1 > $1.1 }

        var rects: [(Node, CGRect)] = []
        squarify(items, in: inner, out: &rects)
        for (k, r) in rects { lay(k, r, depth: depth + 1, isRoot: false, out: &out) }
    }

    private func squarify(_ items: [(Node, Double)], in start: CGRect, out: inout [(Node, CGRect)]) {
        var rect = start
        var i = 0
        while i < items.count {
            let short = Double(min(rect.width, rect.height))
            guard short > 0 else { return }
            var row: [(Node, Double)] = []
            var rowSum = 0.0
            var worst = Double.infinity
            while i < items.count {
                let a = items[i].1
                let sum = rowSum + a
                let maxA = row.first?.1 ?? a
                let minA = a
                let s2 = sum * sum, w2 = short * short
                let w = max(w2 * maxA / s2, s2 / (w2 * minA))
                if row.isEmpty || w <= worst {
                    row.append(items[i]); rowSum = sum; worst = w; i += 1
                } else { break }
            }
            let thick = CGFloat(rowSum / short)
            if rect.width >= rect.height {
                var y = rect.minY
                for (n, a) in row {
                    let h = CGFloat(a) / thick
                    out.append((n, CGRect(x: rect.minX, y: y, width: thick, height: h)))
                    y += h
                }
                rect = CGRect(x: rect.minX + thick, y: rect.minY, width: rect.width - thick, height: rect.height)
            } else {
                var x = rect.minX
                for (n, a) in row {
                    let w = CGFloat(a) / thick
                    out.append((n, CGRect(x: x, y: rect.minY, width: w, height: thick)))
                    x += w
                }
                rect = CGRect(x: rect.minX, y: rect.minY + thick, width: rect.width, height: rect.height - thick)
            }
        }
    }

    // MARK: Drawing

    private var cache: NSImage?

    private static let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private static let labelFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
    private static let nameFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let sizeFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    private static let centered: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        p.alignment = .center
        return p
    }()
    private static let para: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }()

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cache = nil
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        cache = nil
        needsDisplay = true
    }

    /// Renders every tile once into a bitmap, so hovering only has to redraw an outline.
    private func renderCache() -> NSImage? {
        let scale = window?.backingScaleFactor ?? 2
        let w = Int(bounds.width * scale), h = Int(bounds.height * scale)
        guard w > 0, h > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let base = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = bounds.size
        let cg = base.cgContext
        cg.translateBy(x: 0, y: CGFloat(h))
        cg.scaleBy(x: scale, y: -scale)
        let ctx = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for s in strips { drawStrip(s) }
            for t in tiles { drawTile(t) }
        }
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: bounds.size)
        img.addRepresentation(rep)
        return img
    }

    override func draw(_ dirtyRect: NSRect) {
        if tiles.isEmpty {
            let s = scan == nil ? "" : "Scanning…"
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
            let sz = (s as NSString).size(withAttributes: a)
            (s as NSString).draw(at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2), withAttributes: a)
            return
        }
        if let bg = snapshotBackground { bg.setFill(); bounds.fill() }
        if cache == nil || cache!.size != bounds.size { cache = renderCache() }
        cache?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)

        if let sel = selected, let t = tiles.first(where: { $0.node === sel }) {
            let p = NSBezierPath(roundedRect: t.rect.insetBy(dx: 1.5, dy: 1.5), xRadius: radius(t), yRadius: radius(t))
            p.lineWidth = 2.5
            NSColor.controlAccentColor.setStroke()
            p.stroke()
        }
        if let h = hovered, h < tiles.count, !(tiles[h].node === zoom) {
            let t = tiles[h]
            if t.style == .leaf, let parent = t.node.parent, parent !== zoom,
               let g = tiles.first(where: { $0.node === parent }), g.style != .card {
                let gp = NSBezierPath(roundedRect: g.rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
                gp.lineWidth = 1.5
                gp.setLineDash([4, 3], count: 2, phase: 0)
                NSColor.labelColor.withAlphaComponent(0.55).setStroke()
                gp.stroke()
            }
            let p = NSBezierPath(roundedRect: t.rect.insetBy(dx: 1.5, dy: 1.5), xRadius: radius(t), yRadius: radius(t))
            NSColor.white.withAlphaComponent(0.16).setFill()
            p.fill()
            p.lineWidth = 2
            NSColor.labelColor.withAlphaComponent(0.85).setStroke()
            p.stroke()
        }
        if let tip, let tr = tipRect {
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowBlurRadius = 10; sh.shadowOffset = NSSize(width: 0, height: -3)
            sh.shadowColor = NSColor.black.withAlphaComponent(0.3); sh.set()
            let bp = NSBezierPath(roundedRect: tr, xRadius: 8, yRadius: 8)
            NSColor.windowBackgroundColor.withAlphaComponent(0.97).setFill()
            bp.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.separatorColor.setStroke(); bp.lineWidth = 0.5; bp.stroke()
            tip.draw(with: tr.insetBy(dx: 10, dy: 7), options: [.usesLineFragmentOrigin])
        }
    }

    private func makeTip(for t: Tile) -> NSAttributedString {
        let s = NSMutableAttributedString()
        let para = NSMutableParagraphStyle(); para.lineSpacing = 1.5; para.lineBreakMode = .byTruncatingMiddle
        func line(_ text: String, _ font: NSFont, _ color: NSColor) {
            s.append(NSAttributedString(string: (s.length > 0 ? "\n" : "") + text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para]))
        }
        line(t.name, .systemFont(ofSize: 12, weight: .semibold), .labelColor)
        var detail = t.unreadable ? "Locked" : formatSize(t.size)
        if t.isDir && !t.isGroup, let scan {
            scan.lock.lock(); let n = t.node.children.count; scan.lock.unlock()
            detail += "  ·  \(n) item\(n == 1 ? "" : "s")"
        }
        line(detail, .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular), .secondaryLabelColor)
        let hint: String
        if t.isGroup { hint = "Too small to show one by one · double-click to zoom" }
        else if t.isDir { hint = expanded.contains(ObjectIdentifier(t.node)) ? "Click the name to close · double-click to zoom" : "Click to open · double-click to zoom" }
        else { hint = "Double-click to show in Finder" }
        line(hint, .systemFont(ofSize: 11), .tertiaryLabelColor)
        return s
    }

    private func updateTip(at p: CGPoint) {
        if let old = tipRect { setNeedsDisplay(old.insetBy(dx: -14, dy: -14)) }
        guard let tip else { tipRect = nil; return }
        let size = tip.boundingRect(with: NSSize(width: 320, height: 200), options: [.usesLineFragmentOrigin]).size
        var r = CGRect(x: p.x + 16, y: p.y + 20, width: ceil(size.width) + 20, height: ceil(size.height) + 14)
        if r.maxX > bounds.maxX - 4 { r.origin.x = p.x - r.width - 12 }
        if r.maxY > bounds.maxY - 4 { r.origin.y = p.y - r.height - 12 }
        r.origin.x = max(bounds.minX + 4, r.origin.x); r.origin.y = max(bounds.minY + 4, r.origin.y)
        tipRect = r
        setNeedsDisplay(r.insetBy(dx: -14, dy: -14))
    }

    private func drawStrip(_ s: Strip) {
        let r = s.rect.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(s.isCurrent ? 0.10 : 0.06).setFill()
        path.fill()
        let txt = NSMutableAttributedString(string: (s.isCurrent ? "" : "‹ ") + s.name, attributes: [
            .font: Self.headerFont, .foregroundColor: s.isCurrent ? NSColor.labelColor : NSColor.secondaryLabelColor, .paragraphStyle: Self.para])
        txt.append(NSAttributedString(string: "  " + formatSize(s.size), attributes: [.font: Self.sizeFont, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: Self.para]))
        txt.draw(with: CGRect(x: r.minX + 8, y: r.minY + 2, width: r.width - 16, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func stripIndex(at p: CGPoint) -> Int? {
        strips.lastIndex { $0.rect.contains(p) && !$0.isCurrent }
    }

    private func radius(_ t: Tile) -> CGFloat {
        let m = min(t.rect.width, t.rect.height)
        if t.style == .card { return min(10, m / 4) }    // parent folders stay rounded
        if expanded.contains(ObjectIdentifier(t.node)) { return min(6, m / 4) }
        return 0                                           // blocks are square, like SpaceSniffer
    }

    private func drawTile(_ t: Tile) {
        if t.node === zoom { return }                       // the top level is the background
        let gap: CGFloat = t.style == .card ? 2 : (t.rect.width > 6 && t.rect.height > 6 ? 1 : 0.5)
        let r = t.rect.insetBy(dx: gap, dy: gap)
        guard r.width > 0.5, r.height > 0.5 else { return }
        let path = NSBezierPath(roundedRect: r, xRadius: radius(t), yRadius: radius(t))

        switch t.style {
        case .root, .flat:
            return
        case .card:
            // Solid (not see-through) so cards never stack into grey layers
            NSColor.controlBackgroundColor.setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(0.5).setStroke()
            path.lineWidth = 0.5
            path.stroke()
            let box = CGRect(x: r.minX + 7, y: r.minY + 4, width: r.width - 14, height: headerH - 5)
            guard box.width > 20 else { return }
            let s = NSMutableAttributedString(string: t.name, attributes: [.font: Self.headerFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.para])
            s.append(NSAttributedString(string: "  " + formatSize(t.size), attributes: [.font: Self.sizeFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: Self.para]))
            s.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return
        case .label:
            if expanded.contains(ObjectIdentifier(t.node)) {
                NSColor.labelColor.withAlphaComponent(0.07).setFill()
                path.fill()
                NSColor.controlAccentColor.withAlphaComponent(0.5).setStroke()
                path.lineWidth = 1
                path.stroke()
            }
            let box = CGRect(x: r.minX + 4, y: r.minY + 1, width: r.width - 8, height: 14)
            let s = NSMutableAttributedString(string: t.name, attributes: [.font: Self.labelFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: Self.para])
            s.append(NSAttributedString(string: "  " + formatSize(t.size), attributes: [.font: Self.sizeFont, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: Self.para]))
            s.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return
        case .leaf:
            break
        }

        let kind = t.kind
        let dimmed = highlight != nil && kind != highlight
        (dimmed ? kind.color.withAlphaComponent(0.13) : kind.color).setFill()
        path.fill()
        if dimmed { return }
        if kind == .group {
            guard r.width >= 40, r.height >= 17 else { return }
            NSAttributedString(string: t.name + "  " + formatSize(t.size), attributes: [.font: Self.sizeFont, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: Self.para])
                .draw(with: CGRect(x: r.minX + 6, y: r.minY + 4, width: r.width - 12, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return
        }
        if r.width > 8 && r.height > 8 {
            NSGradient(starting: NSColor.white.withAlphaComponent(0.22), ending: NSColor.white.withAlphaComponent(0))?
                .draw(in: path, angle: 90)
        }

        guard r.width >= 40, r.height >= 17 else { return }
        let ink = kind.ink
        if t.isDir, r.width >= 64, r.height >= 22,
           let sym = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
               .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold)) {
            let tinted = NSImage(size: sym.size, flipped: false) { rect in
                sym.draw(in: rect); ink.withAlphaComponent(0.55).set(); rect.fill(using: .sourceAtop); return true
            }
            tinted.draw(in: CGRect(x: r.maxX - sym.size.width - 6, y: r.minY + 5, width: sym.size.width, height: sym.size.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        // Name and size centred in the block
        let box = r.insetBy(dx: t.isDir && r.width >= 64 ? 18 : 6, dy: 3)
        let lineH: CGFloat = 14
        let twoLines = box.height >= lineH * 2
        let y0 = r.midY - (twoLines ? lineH : lineH / 2)
        NSAttributedString(string: t.name, attributes: [.font: Self.nameFont, .foregroundColor: ink, .paragraphStyle: Self.centered])
            .draw(with: CGRect(x: box.minX, y: y0, width: box.width, height: lineH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if twoLines {
            let sizeText = t.unreadable ? "Locked" : formatSize(t.size)
            NSAttributedString(string: sizeText, attributes: [.font: Self.sizeFont, .foregroundColor: ink.withAlphaComponent(0.75), .paragraphStyle: Self.centered])
                .draw(with: CGRect(x: box.minX, y: y0 + lineH, width: box.width, height: lineH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    // MARK: Interaction

    private func tileIndex(at p: CGPoint) -> Int? {
        for i in stride(from: tiles.count - 1, through: 0, by: -1) where tiles[i].rect.contains(p) { return i }
        return nil
    }

    private func describe(_ t: Tile) -> String {
        guard let scan else { return "" }
        scan.lock.lock()
        var path: String
        if t.isGroup, let p = t.node.parent {
            path = (scan.path(of: p) as NSString).appendingPathComponent(t.name)
        } else {
            path = scan.path(of: t.node)
        }
        let items = t.isDir ? t.node.children.count : 0
        scan.lock.unlock()
        path = (path as NSString).abbreviatingWithTildeInPath
        var s = "\(path)   —   \(formatSize(t.size))"
        if t.isDir { s += "   ·   \(items) item\(items == 1 ? "" : "s")" }
        if t.unreadable { s += "   ·   locked (needs Full Disk Access)" }
        if t.isGroup { s += "   ·   too small to show one by one" }
        return s
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let si = stripIndex(at: p) {
            if let old = hovered, old < tiles.count { setNeedsDisplay(tiles[old].rect.insetBy(dx: -3, dy: -3)) }
            hovered = nil
            let s = strips[si]
            let t = NSMutableAttributedString(string: s.name, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor])
            t.append(NSAttributedString(string: "\n" + formatSize(s.size) + "\nClick to go back here", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
            tip = t
            updateTip(at: p)
            return
        }
        let i = tileIndex(at: p)
        if i != hovered {
            if let old = hovered, old < tiles.count { setNeedsDisplay(tiles[old].rect.insetBy(dx: -3, dy: -3)) }
            hovered = i
            if let i {
                setNeedsDisplay(tiles[i].rect.insetBy(dx: -3, dy: -3))
                onHover?(describe(tiles[i]))
                tip = tiles[i].node === zoom ? nil : makeTip(for: tiles[i])
            } else { tip = nil }
        }
        updateTip(at: p)
    }

    override func mouseExited(with event: NSEvent) {
        if let old = hovered, old < tiles.count { setNeedsDisplay(tiles[old].rect.insetBy(dx: -3, dy: -3)) }
        hovered = nil
        tip = nil
        updateTip(at: .zero)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        if let si = stripIndex(at: p) {
            zoomOut(to: strips[si].node)
            return
        }
        guard let i = tileIndex(at: p) else { return }
        let t = tiles[i]
        tip = nil; updateTip(at: p)
        if event.clickCount >= 2 {
            // Double-click: zoom into the folder (the one the first click opened, if any)
            if let f = lastClickedFolder {
                lastClickedFolder = nil
                zoom(into: f, from: tiles.first(where: { $0.node === f })?.rect)
            } else { open(t) }
            return
        }
        lastClickedFolder = nil
        let id = ObjectIdentifier(t.node)
        if t.isDir && !t.isGroup && t.node !== zoom && t.style == .leaf {
            // Single click on a closed folder: open it up in place, and keep going through
            // folders that only hold one big subfolder so there's always something new to see
            expanded.insert(id)
            if let scan {
                scan.lock.lock()
                var n = t.node
                while true {
                    let kids = n.children.filter { $0.size > 0 }
                    guard let big = kids.max(by: { $0.size < $1.size }), big.isDir,
                          Double(big.size) >= Double(n.size) * 0.9 else { break }
                    expanded.insert(ObjectIdentifier(big))
                    n = big
                }
                scan.lock.unlock()
            }
            lastClickedFolder = t.node
            selected = t.node
            fadeNextChange()
            relayout()
        } else if expanded.contains(id) {
            // Click on an opened folder's name strip: close it again (and anything opened inside it)
            expanded = expanded.filter { eid in
                !(tiles.contains { $0.node.isInside(t.node) && ObjectIdentifier($0.node) == eid })
            }
            expanded.remove(id)
            lastClickedFolder = t.node
            selected = t.node
            fadeNextChange()
            relayout()
        } else {
            if t.isDir && !t.isGroup { lastClickedFolder = t.node }
            selected = t.isGroup ? nil : t.node
            needsDisplay = true
        }
    }

    /// Test helper: open the biggest closed folders, as if clicked.
    func expandBiggestForTesting(_ n: Int) {
        let leaves = tiles.filter { $0.isDir && !$0.isGroup && $0.style == .leaf && $0.depth >= 2 }
            .sorted { $0.rect.width * $0.rect.height > $1.rect.width * $1.rect.height }
        for t in leaves.prefix(n) { expanded.insert(ObjectIdentifier(t.node)) }
        relayout()
    }

    private func fadeNextChange() {
        wantsLayer = true
        let tr = CATransition()
        tr.type = .fade
        tr.duration = 0.18
        layer?.add(tr, forKey: "fade")
    }

    private func open(_ t: Tile) {
        if t.isGroup {
            if let p = t.node.parent { zoom(into: p, from: tiles.first(where: { $0.node === p })?.rect) }
        } else if t.isDir {
            zoom(into: t.node, from: t.rect)
        } else {
            revealInFinder(t.node)
        }
    }

    func zoom(into node: Node, from rect: CGRect? = nil) {
        guard node.isDir else { return }
        let before = cache
        zoom = node
        expanded = []
        relayout()
        if let rect, let before { animateZoom(old: before, from: rect, growing: true) } else { fadeNextChange() }
        onZoomChanged?()
    }

    @objc func goUp() {
        guard let scan, let z = zoom, z !== scan.root, let p = z.parent else { return }
        zoomOut(to: p)
    }

    /// Zoom back out to a folder above, shrinking the current view into its block.
    func zoomOut(to node: Node) {
        guard let z = zoom, node !== z else { return }
        let before = cache
        var child: Node = z
        while let p = child.parent, p !== node { child = p }
        zoom = node
        expanded = []
        selected = child
        relayout()
        if let before, let r = tiles.first(where: { $0.node === child })?.rect {
            animateZoom(old: before, from: r, growing: false)
        } else { fadeNextChange() }
        onZoomChanged?()
    }

    /// SpaceSniffer-style zoom: the new view grows out of the block you clicked (or shrinks back into it).
    private func animateZoom(old: NSImage, from rect: CGRect, growing: Bool) {
        wantsLayer = true
        guard let layer else { return }
        if cache == nil || cache!.size != bounds.size { cache = renderCache() }
        guard let new = cache,
              let oldCG = old.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let newCG = new.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let full = convertToLayer(bounds)
        let small = convertToLayer(rect)
        let back = CALayer(); back.frame = full; back.contents = growing ? oldCG : newCG
        let moving = CALayer(); moving.contents = growing ? newCG : oldCG
        moving.masksToBounds = true
        moving.frame = growing ? small : full
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.addSublayer(back); layer.addSublayer(moving)
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.28)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setCompletionBlock { back.removeFromSuperlayer(); moving.removeFromSuperlayer() }
        moving.frame = growing ? full : small
        if !growing { moving.opacity = 0 }
        CATransaction.commit()
    }

    func goHome() {
        guard let scan else { return }
        zoom(into: scan.root)
    }

    override func keyDown(with event: NSEvent) {
        let cmd = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 51 where cmd, 117 where cmd: // ⌘⌫  /  ⌘⌦
            if let s = selected { askToTrash(s) }
        case 51, 53, 126 where cmd: // ⌫, esc, ⌘↑
            goUp()
        case 36, 125 where cmd: // return, ⌘↓
            if let s = selected, let t = tiles.first(where: { $0.node === s }) { open(t) }
        default:
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = tileIndex(at: p) else { return nil }
        let t = tiles[i]
        let target = t.isGroup ? (t.node.parent ?? t.node) : t.node
        selected = target
        needsDisplay = true

        let m = NSMenu()
        func item(_ title: String, _ action: @escaping () -> Void) {
            let it = ClosureMenuItem(title: title, action: action)
            m.addItem(it)
        }
        if target.isDir { item("Open Folder Here") { [weak self] in self?.zoom(into: target) } }
        item("Show in Finder") { [weak self] in self?.revealInFinder(target) }
        if !target.isDir { item("Open") { [weak self] in self?.openFile(target) } }
        item("Copy Path") { [weak self] in
            guard let self, let scan = self.scan else { return }
            scan.lock.lock(); let path = scan.path(of: target); scan.lock.unlock()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
        if let scan, target !== scan.root {
            m.addItem(.separator())
            item("Move to Bin…") { [weak self] in self?.askToTrash(target) }
        }
        return m
    }

    private func revealInFinder(_ node: Node) {
        guard let scan else { return }
        scan.lock.lock(); let path = scan.path(of: node); scan.lock.unlock()
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func openFile(_ node: Node) {
        guard let scan else { return }
        scan.lock.lock(); let path = scan.path(of: node); scan.lock.unlock()
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func askToTrash(_ node: Node) {
        guard let scan, node !== scan.root, !node.isGroup else { return }
        scan.lock.lock()
        let path = scan.path(of: node)
        let size = node.size
        scan.lock.unlock()

        let a = NSAlert()
        a.messageText = "Move “\(node.name)” to the Bin?"
        a.informativeText = "This frees about \(formatSize(size)) once you empty the Bin. Until then you can put it back from the Bin.\n\n\((path as NSString).abbreviatingWithTildeInPath)"
        a.addButton(withTitle: "Move to Bin")
        a.addButton(withTitle: "Cancel")
        a.alertStyle = .warning
        guard a.runModal() == .alertFirstButtonReturn else { return }

        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
        } catch {
            let e = NSAlert()
            e.messageText = "Couldn’t move it to the Bin"
            e.informativeText = error.localizedDescription
            e.runModal()
            return
        }
        scan.lock.lock()
        kindMemo = [:]
        scan.remove(node)
        if let z = zoom, z.isInside(node) { zoom = node.parent }
        scan.lock.unlock()
        selected = nil
        relayout()
        onZoomChanged?()
        onTreeChanged?()
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

enum FileKind: CaseIterable {
    case folder, video, image, audio, archive, document, code, other, group, locked

    static let legend: [FileKind] = [.folder, .video, .image, .audio, .archive, .document, .code, .other]

    var symbol: String {
        switch self {
        case .folder: return "folder.fill"
        case .video: return "film.fill"
        case .image: return "photo.fill"
        case .audio: return "music.note"
        case .archive: return "shippingbox.fill"
        case .document: return "doc.text.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .other: return "questionmark"
        case .group: return "square.grid.3x3.fill"
        case .locked: return "lock.fill"
        }
    }

    var title: String {
        switch self {
        case .folder: return "Folders"
        case .video: return "Video"
        case .image: return "Images"
        case .audio: return "Audio"
        case .archive: return "Installers & zips"
        case .document: return "Documents"
        case .code: return "Code & data"
        case .other: return "Other"
        case .group: return "Small items"
        case .locked: return "Locked"
        }
    }

    var color: NSColor {
        switch self {
        case .folder: return NSColor(srgbRed: 0.38, green: 0.60, blue: 0.86, alpha: 1)
        case .video: return .systemPurple
        case .image: return .systemGreen
        case .audio: return .systemPink
        case .archive: return .systemOrange
        case .document: return .systemYellow
        case .code: return .systemTeal
        case .other: return .systemGray
        case .group: return NSColor.labelColor.withAlphaComponent(0.09)
        case .locked: return NSColor.systemGray.withAlphaComponent(0.6)
        }
    }

    var ink: NSColor {
        self == .document ? NSColor(white: 0, alpha: 0.82) : NSColor(white: 1, alpha: 0.96)
    }

    private static let table: [(Set<String>, FileKind)] = [
        (["mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "braw", "r3d", "prproj", "fcpbundle"], .video),
        (["jpg", "jpeg", "png", "heic", "gif", "tif", "tiff", "psd", "dng", "cr2", "cr3", "nef", "arw", "raw", "webp", "svg", "ai", "sketch", "fig"], .image),
        (["mp3", "wav", "aif", "aiff", "flac", "m4a", "aac", "ogg", "caf", "als", "exs"], .audio),
        (["zip", "dmg", "pkg", "iso", "tar", "gz", "tgz", "7z", "rar", "xip", "bz2", "xz", "ipa", "app"], .archive),
        (["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "txt", "md", "rtf", "csv", "dwg", "dxf", "rvt", "skp"], .document),
        (["swift", "js", "ts", "py", "json", "o", "a", "dylib", "so", "h", "c", "m", "cpp", "rs", "go", "java", "class", "jar", "node", "wasm", "db", "sqlite", "sqlite3", "log", "cache", "bin", "img", "vscdb"], .code),
    ]

    static func of(_ t: Tile) -> FileKind {
        if t.isGroup { return .group }
        if t.unreadable { return .locked }
        return of(name: t.name, isDir: t.isDir)
    }

    static func of(name: String, isDir: Bool) -> FileKind {
        let ext = (name as NSString).pathExtension.lowercased()
        if isDir { return ext == "app" ? .archive : .folder }
        guard !ext.isEmpty else { return .other }
        for (set, k) in table where set.contains(ext) { return k }
        return .other
    }
}
