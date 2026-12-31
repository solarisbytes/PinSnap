import AppKit

extension SelectionView {
    func currentPreviewAnnotations() -> [AnnotationItem] {
        var previewAnnotations = history.annotations
        if let draft = pendingDraftAnnotation() {
            previewAnnotations.append(draft)
        }
        return previewAnnotations
    }

    func drawScene(in context: CGContext) {
        let previewAnnotations = currentPreviewAnnotations()
        if let replay = replayState {
            NSColor(white: 0, alpha: 0.55).setFill()
            NSBezierPath(rect: bounds).fill()
            replay.baseImageNS.draw(in: replay.baseRect, from: .zero, operation: .sourceOver, fraction: 1)
            let shifted = previewAnnotations.map {
                AnnotationEditing.translated(
                    $0,
                    by: CGPoint(x: -replay.baseRect.minX, y: -replay.baseRect.minY)
                )
            }
            context.saveGState()
            context.translateBy(x: replay.baseRect.minX, y: replay.baseRect.minY)
            AnnotationRenderer.drawAnnotationsForPreview(
                shifted,
                in: context,
                baseImage: replay.entry.croppedBaseImage,
                screenSize: replay.baseRect.size,
                patchCache: replay.patchCache
            )
            context.restoreGState()
        } else {
            backgroundImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
            AnnotationRenderer.drawAnnotationsForPreview(
                previewAnnotations,
                in: context,
                baseImage: sourceImage,
                screenSize: screenSize,
                patchCache: effectPatchCache
            )
        }
        if isContentZoomed, let selection = selectionRect, let patch = contentPatchImage() {
            context.saveGState()
            context.clip(to: selection)
            context.interpolationQuality = .high
            patch.draw(in: selection, from: .zero, operation: .sourceOver, fraction: 1)
            context.restoreGState()
        }
        if let selection = selectionRect, selection.width > 0, selection.height > 0 {
            drawSelectionMask(for: selection)
        } else {
            drawIdleMask()
        }
        if let hintText { drawHintBanner(hintText) }
    }

    private func drawSelectionMask(for selection: CGRect) {
        let maskPath = NSBezierPath()
        maskPath.appendRect(bounds)
        maskPath.appendRect(selection)
        maskPath.windingRule = .evenOdd
        HUDStyle.dimMask.setFill()
        maskPath.fill()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 1
        NSColor.white.setStroke()
        border.stroke()
        drawHandles(in: selection)
        drawSizeLabel(for: selection)
        if let selectedItem = selectedAnnotation {
            drawAnnotationSelection(for: contentDisplayAnnotation(selectedItem))
        }
        let hoveredItem = hoveredAnnotationID.flatMap { id -> AnnotationItem? in
            guard id != selectedAnnotationID else { return nil }
            return history.annotations.first(where: { $0.id == id })
        }
        if let hoveredItem {
            AnnotationEditing.drawHoverOverlay(for: contentDisplayAnnotation(hoveredItem))
        }
    }

    private func pendingDraftAnnotation() -> AnnotationItem? {
        guard case let .drawAnnotation(tool, start, current, points, isShift) = dragMode else { return nil }
        return makeAnnotationItem(tool: tool, start: start, end: current, points: points, isShiftPressed: isShift)
    }

    private func drawIdleMask() {
        HUDStyle.dimMask.setFill()
        NSBezierPath(rect: bounds).fill()
        guard let snap = hoveredSnapRect else { return }
        let highlight = NSBezierPath(rect: snap)
        NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
        highlight.fill()
        NSColor.controlAccentColor.setStroke()
        highlight.lineWidth = 2
        highlight.stroke()
    }
}
