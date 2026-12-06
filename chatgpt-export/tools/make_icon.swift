// Generate Resources/AppIcon.icns: light mint background + emerald speech bubble into a tray.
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
    ctx.addPath(shape); ctx.setFillColor(NSColor(srgbRed: 0.95, green: 0.975, blue: 0.965, alpha: 1).cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 0.975, green: 0.99, blue: 0.983, alpha: 1).cgColor,
        NSColor(srgbRed: 0.855, green: 0.925, blue: 0.895, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])

    let green = NSColor(srgbRed: 0.043, green: 0.431, blue: 0.325, alpha: 1).cgColor   // #0B6E53 primary accent
    let u = box.width

    // Speech bubble: rounded rect + bottom-left tail + three dots
    let bw = u * 0.46, bh = u * 0.30
    let b = CGRect(x: box.midX - bw / 2, y: box.minY + u * 0.43, width: bw, height: bh)
    ctx.setFillColor(green)
    ctx.addPath(CGPath(roundedRect: b, cornerWidth: bh * 0.42, cornerHeight: bh * 0.42, transform: nil)); ctx.fillPath()
    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: b.minX + bw * 0.16, y: b.minY + 1))
    tail.addLine(to: CGPoint(x: b.minX + bw * 0.10, y: b.minY - u * 0.075))
    tail.addLine(to: CGPoint(x: b.minX + bw * 0.36, y: b.minY + 1))
    tail.closeSubpath()
    ctx.addPath(tail); ctx.fillPath()
    ctx.setFillColor(NSColor(srgbRed: 0.965, green: 0.98, blue: 0.972, alpha: 1).cgColor)
    for i in -1...1 {
        let r = u * 0.03
        ctx.fillEllipse(in: CGRect(x: b.midX + CGFloat(i) * u * 0.1 - r, y: b.midY - r, width: 2 * r, height: 2 * r))
    }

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
    ctx.setStrokeColor(NSColor(srgbRed: 0.10, green: 0.18, blue: 0.16, alpha: 1).cgColor)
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
