import AppKit

extension NSImage {
    /// Peek in one color, for the menu bar. As a template, it follows the menu bar's color.
    static func peek(description: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            let u = rect.width / 24
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
                NSRect(x: x * u, y: y * u, width: w * u, height: h * u)
            }
            let head = NSBezierPath()
            head.move(to: NSPoint(x: 4 * u, y: 14 * u))
            head.line(to: NSPoint(x: 4 * u, y: 11 * u))
            head.appendArc(withCenter: NSPoint(x: 12 * u, y: 11 * u), radius: 8 * u, startAngle: 180, endAngle: 360)
            head.line(to: NSPoint(x: 20 * u, y: 14 * u))
            head.close()
            for x in [7.2, 12.8] { head.appendOval(in: box(x, 7.8, 4, 4)) }
            head.windingRule = .evenOdd
            NSColor.black.setFill()
            head.fill()
            NSBezierPath(roundedRect: box(2, 15.5, 20, 5.5), xRadius: 1.6 * u, yRadius: 1.6 * u).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}
