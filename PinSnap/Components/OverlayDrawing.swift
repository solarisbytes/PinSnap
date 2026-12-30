import AppKit

/// Shared drawing helpers for selection overlays so screenshot capture and screen recording
/// do not maintain two slightly different sets of handles, size labels, hint banners, and cursors.
@MainActor
enum OverlayDrawing {
    static func drawHandles(
        in selection: CGRect,
        fill: NSColor,
        stroke: NSColor
    ) {
        let side: CGFloat = 7
        let centers = SelectionGeometry.handleCenters(for: selection)
        for handle in SelectionHandle.allCases {
            guard let center = centers[handle] else { continue }
            let rect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 1
            fill.setFill()
            stroke.setStroke()
            path.fill()
            path.stroke()
        }
    }

    static func drawSizeLabel(
        text: String,
        near selection: CGRect,
        in bounds: CGRect,
        borderColor: NSColor? = nil
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let nsText = text as NSString
        let textSize = nsText.size(withAttributes: attributes)
        let padding: CGFloat = 5
        let boxSize = CGSize(width: textSize.width + padding * 2, height: textSize.height + padding * 1.2)
        let box = SelectionGeometry.labelFrame(labelSize: boxSize, near: selection, in: bounds)
        NSColor(white: 0.15, alpha: 0.88).setFill()
        let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
        path.fill()
        if let borderColor {
            borderColor.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        nsText.draw(
            in: box.insetBy(dx: padding, dy: (box.height - textSize.height) / 2),
            withAttributes: attributes
        )
    }

    static func drawHintBanner(
        text: String,
        in bounds: CGRect,
        borderColor: NSColor? = nil
    ) {
        let nsText = text as NSString
        let maxWidth = max(1, bounds.width - 16)
        let maxTextWidth = max(40, maxWidth - 28)
        var fontSize: CGFloat = 13
        var font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        var textSize = nsText.size(withAttributes: [.font: font])
        if textSize.width > maxTextWidth {
            fontSize = max(10, fontSize * maxTextWidth / textSize.width)
            font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
            textSize = nsText.size(withAttributes: [.font: font])
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ]
        let boxSize = CGSize(
            width: min(textSize.width + 28, maxWidth),
            height: min(textSize.height + 16, max(1, bounds.height - 16))
        )
        let preferredOrigin = CGPoint(
            x: bounds.midX - boxSize.width / 2,
            y: bounds.maxY - boxSize.height - 80
        )
        let origin = CGPoint(
            x: min(max(preferredOrigin.x, 8), max(8, bounds.maxX - boxSize.width - 8)),
            y: min(max(preferredOrigin.y, 8), max(8, bounds.maxY - boxSize.height - 8))
        )
        let box = CGRect(origin: origin, size: boxSize)
        let path = NSBezierPath(roundedRect: box, xRadius: HUDStyle.Radius.small, yRadius: HUDStyle.Radius.small)
        NSColor(white: 0.15, alpha: 0.90).setFill()
        path.fill()
        if let borderColor {
            borderColor.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        let textRect = CGRect(
            x: box.minX + 14,
            y: box.midY - textSize.height / 2,
            width: max(1, box.width - 28),
            height: textSize.height
        )
        nsText.draw(in: textRect, withAttributes: attributes)
    }

    nonisolated static func resizeCursor(for handle: SelectionHandle) -> NSCursor {
        switch handle {
        case .top, .bottom:
            .resizeUpDown
        case .left, .right:
            .resizeLeftRight
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            cornerResizeCursor(for: handle)
        }
    }

    private nonisolated static func cornerResizeCursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch handle {
            case .topLeft: return .frameResize(position: .topLeft, directions: .all)
            case .topRight: return .frameResize(position: .topRight, directions: .all)
            case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
            case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
            default: return .crosshair
            }
        }
        switch handle {
        case .topLeft, .bottomRight:
            return diagonalResizeCursor(nwse: true)
        case .topRight, .bottomLeft:
            return diagonalResizeCursor(nwse: false)
        default:
            return .crosshair
        }
    }

    nonisolated static func diagonalResizeCursor(nwse: Bool) -> NSCursor {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: nwse ? -.pi / 4 : .pi / 4)
            let arrow = NSBezierPath()
            arrow.move(to: CGPoint(x: -7.5, y: 0))
            arrow.line(to: CGPoint(x: -3.5, y: 3.5))
            arrow.line(to: CGPoint(x: -3.5, y: 1.2))
            arrow.line(to: CGPoint(x: 3.5, y: 1.2))
            arrow.line(to: CGPoint(x: 3.5, y: 3.5))
            arrow.line(to: CGPoint(x: 7.5, y: 0))
            arrow.line(to: CGPoint(x: 3.5, y: -3.5))
            arrow.line(to: CGPoint(x: 3.5, y: -1.2))
            arrow.line(to: CGPoint(x: -3.5, y: -1.2))
            arrow.line(to: CGPoint(x: -3.5, y: -3.5))
            arrow.close()
            NSColor.white.setStroke()
            arrow.lineWidth = 2.0
            arrow.stroke()
            NSColor.black.setFill()
            arrow.fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 10, y: 10))
    }
}
