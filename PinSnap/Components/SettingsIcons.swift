import AppKit

// MARK: - Sidebar icons

@MainActor
enum SettingsIconFactory {
    private static let iconScale = 17.0 / 20.0

    static func icon(for tab: SettingsTab) -> NSImage {
        let size = NSSize(width: 17, height: 17)
        let image = NSImage(size: size, flipped: true) { _ in
            let path = iconPath(for: tab)
            path.lineWidth = 1.6 * iconScale
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.black.setStroke()
            NSColor.black.setFill()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func iconPath(for tab: SettingsTab) -> NSBezierPath {
        switch tab {
        case .general: generalPath()
        case .capturePin: capturePath()
        case .save: savePath()
        case .shortcuts: shortcutsPath()
        case .mcp: mcpPath()
        }
    }

    private static func point(_ xValue: CGFloat, _ yValue: CGFloat) -> NSPoint {
        NSPoint(x: xValue * iconScale, y: yValue * iconScale)
    }

    private static func generalPath() -> NSBezierPath {
        let path = NSBezierPath()
        path.appendOval(in: NSRect(
            origin: point(7.4, 7.4),
            size: NSSize(width: 5.2 * iconScale, height: 5.2 * iconScale)
        ))
        let spokes: [(NSPoint, NSPoint)] = [
            (point(10, 2.4), point(10, 3.9)),
            (point(10, 16.1), point(10, 17.6)),
            (point(2.4, 10), point(3.9, 10)),
            (point(16.1, 10), point(17.6, 10)),
            (point(4.6, 4.6), point(5.7, 5.7)),
            (point(14.3, 14.3), point(15.4, 15.4)),
            (point(15.4, 4.6), point(14.3, 5.7)),
            (point(5.7, 14.3), point(4.6, 15.4))
        ]
        for (start, end) in spokes {
            path.move(to: start)
            path.line(to: end)
        }
        return path
    }

    private static func capturePath() -> NSBezierPath {
        let path = NSBezierPath()
        path.appendOval(in: NSRect(
            origin: point(7.6, 7.6),
            size: NSSize(width: 4.8 * iconScale, height: 4.8 * iconScale)
        ))
        let corners: [[NSPoint]] = [
            [point(3, 7), point(3, 4.5), point(4.5, 3), point(7, 3)],
            [point(13, 3), point(15.5, 3), point(17, 4.5), point(17, 7)],
            [point(17, 13), point(17, 15.5), point(15.5, 17), point(13, 17)],
            [point(7, 17), point(4.5, 17), point(3, 15.5), point(3, 13)]
        ]
        for corner in corners {
            guard let first = corner.first else { continue }
            path.move(to: first)
            for vertex in corner.dropFirst() {
                path.line(to: vertex)
            }
        }
        return path
    }

    private static func savePath() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: point(10, 3))
        path.line(to: point(10, 12))
        path.move(to: point(6.8, 9))
        path.line(to: point(10, 12.2))
        path.line(to: point(13.2, 9))
        path.move(to: point(4, 15.5))
        path.line(to: point(16, 15.5))
        return path
    }

    private static func shortcutsPath() -> NSBezierPath {
        let path = NSBezierPath()
        path.appendRoundedRect(
            NSRect(
                origin: point(2.6, 5),
                size: NSSize(width: 14.8 * iconScale, height: 10 * iconScale)
            ),
            xRadius: 2 * iconScale,
            yRadius: 2 * iconScale
        )
        let dots = [point(5.6, 8.4), point(8.4, 8.4), point(11.2, 8.4), point(14, 8.4)]
        for dot in dots {
            path.move(to: dot)
            path.line(to: NSPoint(x: dot.x + 0.01, y: dot.y))
        }
        path.move(to: point(6.4, 11.7))
        path.line(to: point(13.6, 11.7))
        return path
    }

    private static func mcpPath() -> NSBezierPath {
        let path = NSBezierPath()
        path.appendOval(in: NSRect(
            origin: point(8.2, 2.4),
            size: NSSize(width: 3.6 * iconScale, height: 3.6 * iconScale)
        ))
        path.appendOval(in: NSRect(
            origin: point(2.6, 12.8),
            size: NSSize(width: 3.6 * iconScale, height: 3.6 * iconScale)
        ))
        path.appendOval(in: NSRect(
            origin: point(13.8, 12.8),
            size: NSSize(width: 3.6 * iconScale, height: 3.6 * iconScale)
        ))
        path.move(to: point(9, 5.8))
        path.line(to: point(5.4, 13))
        path.move(to: point(11, 5.8))
        path.line(to: point(14.6, 13))
        path.move(to: point(6.2, 14.6))
        path.line(to: point(13.8, 14.6))
        return path
    }

    private static let placeholderPalette: [NSColor] = [
        NSColor(srgbRed: 0x2F / 255.0, green: 0x80 / 255.0, blue: 0xED / 255.0, alpha: 1),
        NSColor(srgbRed: 0x61 / 255.0, green: 0x1F / 255.0, blue: 0x69 / 255.0, alpha: 1),
        NSColor(srgbRed: 0xF2 / 255.0, green: 0x4E / 255.0, blue: 0x1E / 255.0, alpha: 1),
        NSColor(srgbRed: 0xFF / 255.0, green: 0xCC / 255.0, blue: 0x00 / 255.0, alpha: 1),
        NSColor(srgbRed: 0x07 / 255.0, green: 0xC1 / 255.0, blue: 0x60 / 255.0, alpha: 1),
        NSColor(srgbRed: 0x2D / 255.0, green: 0x2D / 255.0, blue: 0x2F / 255.0, alpha: 1)
    ]

    static func appPlaceholderIcon(letter: String, bundleID: String) -> NSImage {
        let hash = bundleID.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        let color = placeholderPalette[hash % placeholderPalette.count]
        return NSImage(size: NSSize(width: 28, height: 28), flipped: true) { _ in
            let path = NSBezierPath(
                roundedRect: NSRect(x: 0, y: 0, width: 28, height: 28),
                xRadius: 7,
                yRadius: 7
            )
            color.setFill()
            path.fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let size = (letter as NSString).size(withAttributes: attributes)
            (letter as NSString).draw(
                at: NSPoint(x: (28 - size.width) / 2, y: (28 - size.height) / 2),
                withAttributes: attributes
            )
            return true
        }
    }

    static func permissionStatusIcon(granted: Bool) -> NSImage {
        let color = granted ? NSColor.systemGreen : NSColor.systemOrange
        return NSImage(size: NSSize(width: 15, height: 15), flipped: true) { _ in
            let circleRect = NSRect(x: 0.75, y: 0.75, width: 13.5, height: 13.5)
            color.withAlphaComponent(0.16).setFill()
            NSBezierPath(ovalIn: circleRect).fill()
            if granted {
                let check = NSBezierPath()
                check.move(to: NSPoint(x: 4.2, y: 7.2))
                check.line(to: NSPoint(x: 6.2, y: 9.2))
                check.line(to: NSPoint(x: 9.9, y: 5.2))
                check.lineWidth = 1.5
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                color.setStroke()
                check.stroke()
            } else {
                let mark = NSBezierPath()
                mark.move(to: NSPoint(x: 7.5, y: 4.2))
                mark.line(to: NSPoint(x: 7.5, y: 8.2))
                mark.lineWidth = 1.5
                mark.lineCapStyle = .round
                color.setStroke()
                mark.stroke()
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: 6.6, y: 9.7, width: 1.8, height: 1.8)).fill()
            }
            return true
        }
    }
}
