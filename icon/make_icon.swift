// Draws the Diskli icon and writes <outdir>/AppIcon.icns (+ icon-preview.png)
// Style: modern macOS — deep gradient background, glass-like coloured tiles with
// bright rims, soft sheen and drop shadows (inspired by Journal, Freeform, Passwords).
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r / 255, g / 255, b / 255, a])!
}

func linear(_ ctx: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// A glass tile: coloured body, top sheen, bright rim, glow at the bottom edge, drop shadow.
func glassTile(_ ctx: CGContext, _ r: CGRect, top: CGColor, bottom: CGColor, glow: CGColor) {
    let radius: CGFloat = min(46, min(r.width, r.height) / 3)
    let path = rounded(r, radius)

    // Shadow cast on the background
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 34, color: c(0, 0, 0, 0.6))
    ctx.addPath(path); ctx.setFillColor(bottom); ctx.fillPath()
    ctx.restoreGState()

    // Body
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    linear(ctx, [top, bottom], from: CGPoint(x: r.midX, y: r.maxY), to: CGPoint(x: r.midX, y: r.minY))
    // Soft light pooling at the bottom (like light passing through glass)
    let rg = CGGradient(colorsSpace: cs, colors: [glow, glow.copy(alpha: 0)!] as CFArray, locations: nil)!
    ctx.drawRadialGradient(rg, startCenter: CGPoint(x: r.midX, y: r.minY), startRadius: 0,
                           endCenter: CGPoint(x: r.midX, y: r.minY), endRadius: max(r.width, r.height) * 0.75, options: [])
    // Glossy sheen on the upper part
    let sheen = CGRect(x: r.minX, y: r.midY + r.height * 0.05, width: r.width, height: r.height * 0.45)
    linear(ctx, [c(255, 255, 255, 0.30), c(255, 255, 255, 0.0)], from: CGPoint(x: r.midX, y: sheen.maxY), to: CGPoint(x: r.midX, y: sheen.minY))
    ctx.restoreGState()

    // Bright rim: strongest at the top, fading towards the bottom
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setLineWidth(5)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    linear(ctx, [c(255, 255, 255, 0.85), c(255, 255, 255, 0.15), c(255, 255, 255, 0.35)],
           from: CGPoint(x: r.minX, y: r.maxY), to: CGPoint(x: r.maxX, y: r.minY))
    ctx.restoreGState()
}

func render(_ px: Int) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(px) / S, y: CGFloat(px) / S)

    // Body on the macOS icon grid (824 on 1024) with a soft drop shadow
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = rounded(body, 186)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0, 0, 0, 0.35))
    ctx.addPath(shape); ctx.setFillColor(c(10, 10, 12)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    // Black background, like Activity Monitor and Passwords
    linear(ctx, [c(46, 46, 50), c(22, 22, 25), c(8, 8, 10)], from: CGPoint(x: 512, y: 924), to: CGPoint(x: 512, y: 100))
    // A faint disk platter behind the tiles
    for (radius, alpha) in [(380.0, 0.10), (300.0, 0.07), (220.0, 0.05)] as [(CGFloat, CGFloat)] {
        ctx.addEllipse(in: CGRect(x: 512 - radius, y: 512 - radius, width: radius * 2, height: radius * 2))
        ctx.setStrokeColor(c(255, 255, 255, alpha)); ctx.setLineWidth(3); ctx.strokePath()
    }
    // Light from the top
    let top = CGGradient(colorsSpace: cs, colors: [c(255, 255, 255, 0.10), c(255, 255, 255, 0)] as CFArray, locations: nil)!
    ctx.drawRadialGradient(top, startCenter: CGPoint(x: 512, y: 980), startRadius: 0, endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])

    // The map: four glass tiles laid out like a real treemap
    let inner = CGRect(x: 214, y: 214, width: 596, height: 596)
    let g: CGFloat = 26
    let leftW: CGFloat = 330
    let rx = inner.minX + leftW + g, rw = inner.maxX - rx
    let topH: CGFloat = 290
    let lowH = inner.height - topH - g

    glassTile(ctx, CGRect(x: inner.minX, y: inner.minY, width: leftW, height: inner.height),
              top: c(214, 140, 255), bottom: c(140, 60, 225), glow: c(255, 170, 255, 0.55))     // purple
    glassTile(ctx, CGRect(x: rx, y: inner.maxY - topH, width: rw, height: topH),
              top: c(110, 230, 140), bottom: c(30, 170, 90), glow: c(190, 255, 170, 0.5))       // green
    let blueH: CGFloat = 160
    glassTile(ctx, CGRect(x: rx, y: inner.minY + lowH - blueH, width: rw, height: blueH),
              top: c(110, 185, 255), bottom: c(20, 110, 240), glow: c(140, 230, 255, 0.55))      // blue
    glassTile(ctx, CGRect(x: rx, y: inner.minY, width: rw, height: lowH - blueH - g),
              top: c(255, 200, 90), bottom: c(250, 130, 20), glow: c(255, 240, 150, 0.55))      // orange

    // Hairline edge
    ctx.addPath(shape); ctx.setStrokeColor(c(255, 255, 255, 0.12)); ctx.setLineWidth(3); ctx.strokePath()
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: out).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try! render(s).write(to: iconset.appendingPathComponent("icon_\(s)x\(s).png"))
    try! render(s * 2).write(to: iconset.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", URL(fileURLWithPath: out).appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
try! render(1024).write(to: URL(fileURLWithPath: out).appendingPathComponent("icon-preview.png"))
print("icon done")
