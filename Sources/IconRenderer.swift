import AppKit

/// Draws the Mesh icon: a speech bubble with three connected dots on warm charcoal.
/// Shared by the app (live Dock icon in the chosen accent) and scripts/make-icon (bundle icon).
func renderMeshIcon(pixels px: Int, bubbleHex: UInt32, markHex: UInt32 = 0x1E1E1C) -> NSBitmapImageRep {
    func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)

    // Rounded square on the macOS icon grid (824/1024 content area).
    let inset = s * 100 / 1024
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(starting: color(0x3A3935), ending: color(0x1C1C1A))!.draw(in: bg, angle: -90)
    NSColor(white: 1, alpha: 0.06).setStroke()
    bg.lineWidth = max(1, s / 256)
    bg.stroke()

    // Speech bubble.
    let b = NSRect(x: rect.minX + rect.width * 0.19, y: rect.minY + rect.height * 0.30,
                   width: rect.width * 0.62, height: rect.height * 0.46)
    let bubble = NSBezierPath(roundedRect: b, xRadius: b.height * 0.46, yRadius: b.height * 0.46)
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: b.minX + b.width * 0.20, y: b.minY + b.height * 0.15))
    tail.line(to: NSPoint(x: b.minX + b.width * 0.10, y: b.minY - b.height * 0.26))
    tail.line(to: NSPoint(x: b.minX + b.width * 0.44, y: b.minY + b.height * 0.04))
    tail.close()
    color(bubbleHex).setFill()
    bubble.fill()
    tail.fill()

    // Three connected dots — a small "mesh".
    let r = b.height * 0.085
    let centers = (-1...1).map { NSPoint(x: b.midX + CGFloat($0) * r * 3.2, y: b.midY) }
    color(markHex).setStroke()
    let line = NSBezierPath()
    line.lineWidth = max(1, r * 0.45)
    line.move(to: centers[0])
    line.line(to: centers[2])
    line.stroke()
    color(markHex).setFill()
    for c in centers { NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill() }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}
