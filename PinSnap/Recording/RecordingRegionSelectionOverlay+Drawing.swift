import AppKit

extension RecordingRegionOverlayView {
    private var visibleSelection: CGRect? {
        guard let selection = selectionRect, selection.width > 0, selection.height > 0 else { return nil }
        return selection
    }

    func drawScene() {
        drawDimMask()
        if let selection = visibleSelection {
            drawSelectionBorder(selection)
            drawHandles(in: selection)
            drawSizeLabel(for: selection)
        } else if let snap = hoveredSnapRect {
            drawSnapHighlight(snap)
        }
        drawHintBanner()
    }

    private func drawDimMask() {
        let maskPath = NSBezierPath()
        maskPath.appendRect(bounds)
        if let selection = visibleSelection {
            maskPath.appendRect(selection)
            maskPath.windingRule = .evenOdd
        }
        NSColor(white: 0, alpha: 0.4).setFill()
        maskPath.fill()
    }

    private func drawSelectionBorder(_ selection: CGRect) {
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 2
        NSColor.systemRed.setStroke()
        border.stroke()
    }

    private func drawHandles(in selection: CGRect) {
        let side: CGFloat = 7
        let centers = SelectionGeometry.handleCenters(for: selection)
        for handle in SelectionHandle.allCases {
            guard let center = centers[handle] else { continue }
            let rect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 1
            NSColor.white.setFill()
            NSColor.systemRed.setStroke()
            path.fill()
            path.stroke()
        }
    }

    private func drawSnapHighlight(_ rect: CGRect) {
        let highlight = NSBezierPath(rect: rect)
        NSColor.systemRed.withAlphaComponent(0.12).setFill()
        highlight.fill()
        NSColor.systemRed.setStroke()
        highlight.lineWidth = 2
        highlight.stroke()
    }

    private func drawSizeLabel(for selection: CGRect) {
        let pixelRect = screen.pixelRect(for: selection)
        let text = "\(Int(pixelRect.width.rounded())) × \(Int(pixelRect.height.rounded())) px" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = text.size(withAttributes: attributes)
        let padding: CGFloat = 5
        let boxSize = CGSize(width: textSize.width + padding * 2, height: textSize.height + padding * 1.2)
        let box = SelectionGeometry.labelFrame(labelSize: boxSize, near: selection, in: bounds)
        NSColor(white: 0.15, alpha: 0.88).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        NSColor.systemRed.withAlphaComponent(0.85).setStroke()
        let border = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
        border.lineWidth = 1
        border.stroke()
        text.draw(
            in: box.insetBy(dx: padding, dy: (box.height - textSize.height) / 2),
            withAttributes: attributes
        )
    }

    private func drawHintBanner() {
        let message = selectionRect == nil ? hintText : L10n.tr("record.selection.adjustHint")
        let text = message as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = text.size(withAttributes: attributes)
        let boxSize = CGSize(
            width: min(textSize.width + 28, max(1, bounds.width - 16)),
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
        NSColor(white: 0.15, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        NSColor.systemRed.withAlphaComponent(0.9).setStroke()
        let border = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        border.lineWidth = 1
        border.stroke()
        text.draw(in: box.insetBy(dx: 14, dy: 8), withAttributes: attributes)
    }
}
