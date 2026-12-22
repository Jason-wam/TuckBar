import AppKit

/// Draws the TuckBar brand mark (double chevron + diamond) as template images.
enum Brand {
    /// Menu bar template icon.
    static func statusIcon(size: CGFloat = 19) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        defer { img.unlockFocus() }

        let s = size / 64.0
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * s, y: size - y * s) }

        // Leading diamond
        NSColor.black.setFill()
        let diamond = NSBezierPath()
        diamond.move(to: p(8.36, 26.56))
        diamond.line(to: p(13.8, 32))
        diamond.line(to: p(8.36, 37.44))
        diamond.line(to: p(2.92, 32))
        diamond.close()
        diamond.fill()

        // First (faded) chevron
        let c1 = NSBezierPath()
        c1.move(to: p(20.42, 13))
        c1.line(to: p(39.42, 32))
        c1.line(to: p(20.42, 51))
        c1.lineWidth = 8 * s
        c1.lineJoinStyle = .miter
        c1.lineCapStyle = .butt
        NSColor.black.withAlphaComponent(0.62).setStroke()
        c1.stroke()

        // Second chevron
        let c2 = NSBezierPath()
        c2.move(to: p(36.42, 13))
        c2.line(to: p(55.42, 32))
        c2.line(to: p(36.42, 51))
        c2.lineWidth = 8 * s
        c2.lineJoinStyle = .miter
        c2.lineCapStyle = .butt
        NSColor.black.setStroke()
        c2.stroke()

        img.isTemplate = true
        return img
    }

    /// Full color brand icon for UI headers.
    static func brandIcon(size: CGFloat = 24) -> NSImage {
        if let url = Bundle.main.url(forResource: "AppIconSmall", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            img.size = NSSize(width: size, height: size)
            return img
        }
        // Fallback: tinted template mark on a rounded blue tile.
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        let path = NSBezierPath(roundedRect: rect, xRadius: size * 0.26, yRadius: size * 0.26)
        NSColor(hex: 0x2F7CF6).setFill()
        path.fill()
        let mark = statusIcon(size: size * 0.72)
        mark.isTemplate = false
        mark.draw(in: NSRect(x: size * 0.14, y: size * 0.14, width: size * 0.72, height: size * 0.72))
        img.unlockFocus()
        return img
    }
}