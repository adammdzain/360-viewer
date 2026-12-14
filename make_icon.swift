// Draws the 360 Viewer app icon and writes an .iconset folder. Usage: swift make_icon.swift OUT.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
    NSGradient(colors: [NSColor(calibratedRed: 0.05, green: 0.22, blue: 0.42, alpha: 1),
                        NSColor(calibratedRed: 0.10, green: 0.55, blue: 0.80, alpha: 1)])!
        .draw(in: shape, angle: 90)

    // Globe: circle + meridian ellipses + equator
    let r = tile.width * 0.30
    let c = NSPoint(x: tile.midX, y: tile.midY + tile.height * 0.06)
    NSColor.white.withAlphaComponent(0.92).setStroke()
    let lw = max(1, s * 0.018)
    let globe = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    globe.lineWidth = lw; globe.stroke()
    for f in [0.45, 0.85] as [CGFloat] {
        let e = NSBezierPath(ovalIn: NSRect(x: c.x - r * f, y: c.y - r, width: 2 * r * f, height: 2 * r))
        e.lineWidth = lw * 0.8; e.stroke()
    }
    for f in [-0.5, 0, 0.5] as [CGFloat] {
        let y = c.y + r * f
        let half = sqrt(max(0, r * r - (r * f) * (r * f)))
        let l = NSBezierPath(); l.move(to: NSPoint(x: c.x - half, y: y)); l.line(to: NSPoint(x: c.x + half, y: y))
        l.lineWidth = lw * 0.8; l.stroke()
    }
    // Orbit arrow around the globe
    let orbit = NSBezierPath()
    orbit.appendArc(withCenter: c, radius: r * 1.28, startAngle: 200, endAngle: 160, clockwise: false)
    orbit.lineWidth = lw * 1.3
    NSColor(calibratedRed: 1, green: 0.78, blue: 0.25, alpha: 1).setStroke()
    let t = NSAffineTransform(); t.translateX(by: c.x, yBy: c.y); t.scaleX(by: 1, yBy: 0.32); t.translateX(by: -c.x, yBy: -c.y)
    let squashed = t.transform(orbit); squashed.lineWidth = lw * 1.3; squashed.stroke()

    // "360°" label
    let font = NSFont.systemFont(ofSize: tile.width * 0.17, weight: .heavy)
    let label = NSAttributedString(string: "360°", attributes: [.font: font, .foregroundColor: NSColor.white])
    let ls = label.size()
    label.draw(at: NSPoint(x: tile.midX - ls.width / 2, y: tile.minY + tile.height * 0.06))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
