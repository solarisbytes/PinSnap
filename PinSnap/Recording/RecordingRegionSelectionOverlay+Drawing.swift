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
        HUDStyle.dimMask.setFill()
        maskPath.fill()
    }

    private func drawSelectionBorder(_ selection: CGRect) {
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 2
        NSColor.systemRed.setStroke()
        border.stroke()
    }

    private func drawHandles(in selection: CGRect) {
        OverlayDrawing.drawHandles(in: selection, fill: .white, stroke: .systemRed)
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
        let text = "\(Int(pixelRect.width.rounded())) × \(Int(pixelRect.height.rounded())) px"
        OverlayDrawing.drawSizeLabel(
            text: text,
            near: selection,
            in: bounds,
            borderColor: NSColor.systemRed.withAlphaComponent(0.85)
        )
    }

    private func drawHintBanner() {
        let message = selectionRect == nil ? hintText : L10n.tr("record.selection.adjustHint")
        OverlayDrawing.drawHintBanner(
            text: message,
            in: bounds,
            borderColor: NSColor.systemRed.withAlphaComponent(0.9)
        )
    }
}
