// Draws the Disk Map icon and writes <outdir>/AppIcon.icns
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let S: CGFloat = 1024

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / S, y: CGFloat(px) / S)

    // Rounded square with a deep blue gradient (macOS icon grid: 824 on 1024)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill(); path.fill()
    ctx.restoreGState()
    path.addClip()
    NSGradient(colors: [NSColor(calibratedWhite: 0.28, alpha: 1),
                        NSColor(calibratedWhite: 0.10, alpha: 1)])!.draw(in: body, angle: -90)
    // Soft light from the top
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
        .draw(in: CGRect(x: 100, y: 560, width: 824, height: 364), angle: -90)

    // Treemap blocks
    let tiles: [(CGRect, NSColor)] = [
        (CGRect(x: 170, y: 170, width: 400, height: 684), NSColor(calibratedHue: 0.11, saturation: 0.45, brightness: 0.92, alpha: 1)),
        (CGRect(x: 582, y: 520, width: 272, height: 334), NSColor(calibratedHue: 0.76, saturation: 0.42, brightness: 0.92, alpha: 1)),
        (CGRect(x: 582, y: 330, width: 272, height: 178), NSColor(calibratedHue: 0.34, saturation: 0.42, brightness: 0.90, alpha: 1)),
        (CGRect(x: 582, y: 170, width: 150, height: 148), NSColor(calibratedHue: 0.07, saturation: 0.50, brightness: 0.95, alpha: 1)),
        (CGRect(x: 744, y: 170, width: 110, height: 148), NSColor(calibratedHue: 0.92, saturation: 0.40, brightness: 0.92, alpha: 1)),
        (CGRect(x: 190, y: 190, width: 360, height: 300), NSColor(calibratedHue: 0.58, saturation: 0.42, brightness: 0.95, alpha: 1)),
        (CGRect(x: 190, y: 502, width: 170, height: 300), NSColor(calibratedHue: 0.34, saturation: 0.42, brightness: 0.88, alpha: 1)),
        (CGRect(x: 372, y: 502, width: 178, height: 300), NSColor(calibratedHue: 0.76, saturation: 0.40, brightness: 0.88, alpha: 1)),
    ]
    for (r, c) in tiles {
        let p = NSBezierPath(roundedRect: r, xRadius: 22, yRadius: 22)
        c.setFill(); p.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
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
try! render(512).write(to: URL(fileURLWithPath: out).appendingPathComponent("icon-preview.png"))
print("icon done")
