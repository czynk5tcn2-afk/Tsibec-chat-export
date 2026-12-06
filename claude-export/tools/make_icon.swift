// Generate Resources/AppIcon.icns: ivory background + terracotta starburst into a tray.
// Usage: swift tools/make_icon.swift (run from project root)
import AppKit

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // macOS icon grid: 824/1024 rounded squircle
    let inset = s * 100 / 1024
    let box = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = CGPath(roundedRect: box, cornerWidth: box.width * 0.225, cornerHeight: box.width * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.025,
                  color: NSColor(white: 0, alpha: 0.28).cgColor)
    ctx.addPath(shape); ctx.setFillColor(NSColor(srgbRed: 0.98, green: 0.965, blue: 0.94, alpha: 1).cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 0.992, green: 0.984, blue: 0.965, alpha: 1).cgColor,
        NSColor(srgbRed: 0.937, green: 0.910, blue: 0.863, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])

    let clay = NSColor(srgbRed: 0.776, green: 0.384, blue: 0.259, alpha: 1).cgColor   // #C66242
    let u = box.width

    // Starburst: 11 alternating rays
    let c = CGPoint(x: box.midX, y: box.minY + u * 0.58)
    let lengths: [CGFloat] = [0.25, 0.19, 0.23, 0.17, 0.24, 0.20, 0.22, 0.16, 0.25, 0.18, 0.21]
    ctx.setFillColor(clay)
    for (i, l) in lengths.enumerated() {
        let a = CGFloat(i) / CGFloat(lengths.count) * 2 * .pi + 0.12
        let r0 = u * 0.035, r1 = u * l * 1.12, w = u * 0.04
        let dir = CGPoint(x: cos(a), y: sin(a)), nrm = CGPoint(x: -sin(a), y: cos(a))
        let p = CGMutablePath()
        p.move(to: CGPoint(x: c.x + dir.x * r0 + nrm.x * w, y: c.y + dir.y * r0 + nrm.y * w))
        p.addLine(to: CGPoint(x: c.x + dir.x * r1 + nrm.x * w * 0.35, y: c.y + dir.y * r1 + nrm.y * w * 0.35))
        p.addQuadCurve(to: CGPoint(x: c.x + dir.x * r1 - nrm.x * w * 0.35, y: c.y + dir.y * r1 - nrm.y * w * 0.35),
                       control: CGPoint(x: c.x + dir.x * (r1 + w * 0.6), y: c.y + dir.y * (r1 + w * 0.6)))
        p.addLine(to: CGPoint(x: c.x + dir.x * r0 - nrm.x * w, y: c.y + dir.y * r0 - nrm.y * w))
        p.closeSubpath()
        ctx.addPath(p); ctx.fillPath()
    }
    ctx.fillEllipse(in: CGRect(x: c.x - u * 0.07, y: c.y - u * 0.07, width: u * 0.14, height: u * 0.14))

    // Tray: upward-opening rounded U shape
    let tray = CGMutablePath()
    let tl = box.minX + u * 0.27, tr = box.maxX - u * 0.27, top = box.minY + u * 0.30, bottom = box.minY + u * 0.18
    tray.move(to: CGPoint(x: tl, y: top))
    tray.addLine(to: CGPoint(x: tl, y: bottom + u * 0.04))
    tray.addQuadCurve(to: CGPoint(x: tl + u * 0.04, y: bottom), control: CGPoint(x: tl, y: bottom))
    tray.addLine(to: CGPoint(x: tr - u * 0.04, y: bottom))
    tray.addQuadCurve(to: CGPoint(x: tr, y: bottom + u * 0.04), control: CGPoint(x: tr, y: bottom))
    tray.addLine(to: CGPoint(x: tr, y: top))
    ctx.addPath(tray)
    ctx.setStrokeColor(NSColor(srgbRed: 0.24, green: 0.22, blue: 0.20, alpha: 1).cgColor)
    ctx.setLineWidth(u * 0.045); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = "build/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(set)/icon_\(name).png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print("Generated Resources/AppIcon.icns")
