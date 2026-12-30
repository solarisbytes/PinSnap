import AppKit

extension ToolbarIconLibrary {
    /// Vector path from the approved V2 preview (SF Symbols textformat variants localize to CJK characters).
    static func makePreviewTextImage(accessibilityDescription: String?) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.35
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: NSPoint(x: 3.33, y: 12))
            path.line(to: NSPoint(x: 3.33, y: 13.33))
            path.line(to: NSPoint(x: 12.67, y: 13.33))
            path.line(to: NSPoint(x: 12.67, y: 12))
            path.move(to: NSPoint(x: 8, y: 13.33))
            path.line(to: NSPoint(x: 8, y: 2.67))
            path.move(to: NSPoint(x: 6, y: 2.67))
            path.line(to: NSPoint(x: 10, y: 2.67))
            path.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    static func customColorImage() -> NSImage {
        let size = NSSize(width: 26, height: 26)
        return NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let center = CGPoint(x: 13, y: 13)
            let colors = [
                NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1),
                NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1),
                NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1),
                NSColor(srgbRed: 0.2, green: 0.68, blue: 0.9, alpha: 1),
                NSColor(srgbRed: 0.75, green: 0.37, blue: 0.95, alpha: 1),
                NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1)
            ]
            let steps = 72
            let stepAngle = CGFloat(2 * Double.pi) / CGFloat(steps)
            for step in 0 ..< steps {
                let progress = CGFloat(step) / CGFloat(steps)
                let scaled = progress * CGFloat(colors.count - 1)
                let lower = min(Int(scaled), colors.count - 2)
                let blend = scaled - CGFloat(lower)
                let color = colors[lower].blended(withFraction: blend, of: colors[lower + 1]) ?? colors[0]
                let startAngle = progress * .pi * 2
                let endAngle = startAngle + stepAngle + 0.02
                context.setFillColor(color.cgColor)
                context.beginPath()
                context.move(to: center)
                context.addArc(
                    center: center,
                    radius: 10.5,
                    startAngle: startAngle,
                    endAngle: endAngle,
                    clockwise: false
                )
                context.closePath()
                context.fillPath()
            }
            context.setFillColor(NSColor(white: 0.15, alpha: 1).cgColor)
            context.fillEllipse(in: CGRect(x: center.x - 6.5, y: center.y - 6.5, width: 13, height: 13))

            NSColor.white.withAlphaComponent(0.95).setStroke()
            let plus = NSBezierPath()
            plus.lineWidth = 1.6
            plus.lineCapStyle = .round
            plus.move(to: NSPoint(x: 9.5, y: 13))
            plus.line(to: NSPoint(x: 16.5, y: 13))
            plus.move(to: NSPoint(x: 13, y: 9.5))
            plus.line(to: NSPoint(x: 13, y: 16.5))
            plus.stroke()
            return true
        }
    }
}
