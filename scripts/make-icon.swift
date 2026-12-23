// Draws the Mesh app icon and writes an .iconset folder.
// Usage: swiftc scripts/make-icon.swift -o /tmp/make-icon && /tmp/make-icon Mesh.iconset && iconutil -c icns Mesh.iconset
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Mesh.iconset"
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)

    // Rounded-square background on the macOS icon grid (824/1024 content area).
    let inset = s * 100 / 1024
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(starting: NSColor(srgbRed: 0.40, green: 0.36, blue: 0.98, alpha: 1),
               ending: NSColor(srgbRed: 0.12, green: 0.78, blue: 0.80, alpha: 1))!.draw(in: bg, angle: -60)

    // Speech bubble.
    let b = NSRect(x: rect.minX + rect.width * 0.19, y: rect.minY + rect.height * 0.30,
                   width: rect.width * 0.62, height: rect.height * 0.46)
    let bubble = NSBezierPath(roundedRect: b, xRadius: b.height * 0.46, yRadius: b.height * 0.46)
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: b.minX + b.width * 0.20, y: b.minY + b.height * 0.15))
    tail.line(to: NSPoint(x: b.minX + b.width * 0.10, y: b.minY - b.height * 0.26))
    tail.line(to: NSPoint(x: b.minX + b.width * 0.44, y: b.minY + b.height * 0.04))
    tail.close()
    NSColor.white.setFill()
    bubble.fill()
    tail.fill()

    // Three connected dots — a small "mesh".
    let r = b.height * 0.085
    let centers = (-1...1).map { NSPoint(x: b.midX + CGFloat($0) * r * 3.2, y: b.midY) }
    let color = NSColor(srgbRed: 0.30, green: 0.50, blue: 0.95, alpha: 1)
    color.setStroke()
    let line = NSBezierPath()
    line.lineWidth = max(1, r * 0.45)
    line.move(to: centers[0]); line.line(to: centers[2])
    line.stroke()
    color.setFill()
    for c in centers { NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill() }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    try render(px).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
print("Wrote \(out)")
