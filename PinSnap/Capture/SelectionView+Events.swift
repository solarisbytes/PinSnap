import AppKit

extension SelectionView {
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        handleExternalMouseDown(
            atPrimaryLocal: point,
            clickCount: event.clickCount,
            isShiftPressed: event.modifierFlags.contains(.shift)
        )
    }

    func handleExternalMouseDown(atPrimaryLocal point: CGPoint, clickCount: Int, isShiftPressed: Bool) {
        commitPendingOpacityChangeIfNeeded()
        if isShowingInlineConfirmation {
            if let bar = inlineConfirmBar, !bar.frame.contains(pointInOverlayView(point, view: bar)) {
                cancelInlineConfirmation()
            }
            return
        }
        if isEditingExactSize {
            if let editor = exactSizeEditorView, editor.frame.contains(pointInOverlayView(point, view: editor)) {
                return
            }
            if !commitExactSizeInput() { cancelExactSizeInput() }
            return
        }
        if isPointOverToolbar(point) { return }
        toolbarView.hideTransientOverlaysForInteraction()
        if activeTextField != nil { commitActiveTextIfNeeded() }
        window?.makeFirstResponder(self)
        mouseDownPoint = point
        didDragSinceMouseDown = false
        handleMouseDown(at: point, clickCount: clickCount, isShiftPressed: isShiftPressed)
        notifySceneSync()
    }

    func handleSelectionRectMouseDown(at point: CGPoint, current: CGRect, clickCount: Int) {
        if let handle = SelectionGeometry.hitTestHandle(at: point, in: current) {
            beginDragInteraction(.resize(handle: handle, originalRect: current))
        } else if current.contains(point) {
            if clickCount >= 2 {
                dragMode = nil
                onConfirmCopy?()
                return
            }
            beginDragInteraction(.move(startMouse: point, originalRect: current), cursorPoint: point)
        } else {
            beginNewSelection(at: point)
        }
    }

    func beginDragInteraction(_ mode: DragMode, cursorPoint: CGPoint? = nil) {
        dragMode = mode
        hoveredAnnotationID = nil
        toolbarView.hideTransientOverlaysForInteraction()
        magnifierView.isHidden = true
        if let cursorPoint {
            updateCursor(for: cursorPoint)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragMode != nil else { return }
        let point = unifiedPoint(from: event)
        handleExternalDrag(toPrimaryLocal: point, isShiftPressed: event.modifierFlags.contains(.shift))
    }

    func handleExternalDrag(toPrimaryLocal point: CGPoint, isShiftPressed: Bool) {
        guard let mode = dragMode else { return }
        if let start = mouseDownPoint, AnnotationSessionLogic.exceedsDragThreshold(from: start, to: point) {
            didDragSinceMouseDown = true
        }
        applyDrag(mode, at: point, isShiftPressed: isShiftPressed)
        updateCursor(for: point)
        notifySceneSync()
    }

    func unifiedPoint(from event: NSEvent) -> CGPoint {
        if let layout = multiScreenLayout {
            let global: CGPoint = if let window {
                window.convertPoint(toScreen: event.locationInWindow)
            } else {
                NSEvent.mouseLocation
            }
            return CGPoint(x: global.x - layout.primaryFrame.minX, y: global.y - layout.primaryFrame.minY)
        }
        return convert(event.locationInWindow, from: nil)
    }

    override func flagsChanged(with event: NSEvent) {
        if case let .drawAnnotation(tool, start, current, points, _) = dragMode {
            dragMode = .drawAnnotation(
                tool: tool,
                start: start,
                current: current,
                points: points,
                isShiftPressed: event.modifierFlags.contains(.shift)
            )
            needsDisplay = true
        }
        super.flagsChanged(with: event)
    }

    private func applyDrag(_ mode: DragMode, at point: CGPoint, isShiftPressed: Bool) {
        let activeBounds = interactionBounds
        if applySelectionDrag(mode, at: point, in: activeBounds) { return }
        let annotationPoint = contentSourcePoint(fromDisplayPoint: point)
        switch mode {
        case let .drawAnnotation(tool, start, _, points, _):
            let updated = AnnotationSessionLogic.drawPoints(tool: tool, existing: points, next: annotationPoint)
            dragMode = .drawAnnotation(
                tool: tool,
                start: start,
                current: annotationPoint,
                points: updated,
                isShiftPressed: isShiftPressed
            )
        case let .eraseAnnotations(baseline, lastPoint):
            eraseAlongSegment(from: lastPoint, to: annotationPoint)
            dragMode = .eraseAnnotations(baseline: baseline, lastPoint: annotationPoint)
        case let .moveAnnotation(id, startMouse, original, _):
            let delta = CGPoint(x: annotationPoint.x - startMouse.x, y: annotationPoint.y - startMouse.y)
            history.previewReplace(id: id, with: AnnotationEditing.moved(original, by: delta, in: activeBounds))
        case let .resizeAnnotation(id, handle, original, _):
            history.previewReplace(
                id: id,
                with: AnnotationEditing.resized(
                    original,
                    handle: handle,
                    to: annotationPoint,
                    in: activeBounds,
                    lockAspectRatio: isShiftPressed
                )
            )
        default:
            break
        }
    }

    private func applySelectionDrag(_ mode: DragMode, at point: CGPoint, in activeBounds: CGRect) -> Bool {
        switch mode {
        case let .newSelection(start):
            if didDragSinceMouseDown {
                hoveredSnapRect = nil
                selectionRect = SelectionGeometry.makeRect(from: start, to: point, in: activeBounds)
            }
            return true
        case let .move(startMouse, originalRect):
            let proposed = CGPoint(
                x: originalRect.origin.x + (point.x - startMouse.x),
                y: originalRect.origin.y + (point.y - startMouse.y)
            )
            selectionRect = SelectionGeometry.move(rect: originalRect, proposedOrigin: proposed, in: activeBounds)
            return true
        case let .resize(handle, originalRect):
            selectionRect = SelectionGeometry.resize(
                rect: originalRect,
                handle: handle,
                to: point,
                in: activeBounds,
                minSize: minSelectionPointSize(),
                aspectRatio: aspectRatio
            )
            return true
        default:
            return false
        }
    }

    private func eraseAlongSegment(from start: CGPoint, to end: CGPoint) {
        AnnotationSessionLogic.eraseAlongSegment(from: start, to: end, history: &history)
    }

    func minSelectionPointSize() -> CGSize {
        coordinateContext.minSelectionPointSize(
            for: selectionRect,
            selectionIsValid: hasValidSelection
        )
    }

    override func mouseUp(with event: NSEvent) {
        handleExternalMouseUp(atPrimaryLocal: unifiedPoint(from: event))
    }

    func handleExternalMouseUp(atPrimaryLocal releasePoint: CGPoint) {
        defer {
            mouseDownPoint = nil
            didDragSinceMouseDown = false
        }
        if finishAnnotationDragIfNeeded() {
            updateCursor(for: releasePoint)
            onSceneNeedsSync?()
            return
        }
        if case .newSelection = dragMode, !didDragSinceMouseDown, !isReplayingHistory {
            let snap = hoveredSnapRect
                ?? WindowSnappingService.hitTestCandidate(at: releasePoint, in: windowCandidates)
            if let snap {
                selectionRect = snap
                hoveredSnapRect = nil
            }
        }
        if !hasValidSelection { selectionRect = nil }
        dragMode = nil
        updateCursor(for: releasePoint)
        layoutToolbar()
        notifySceneSync()
    }

    override func rightMouseDown(with _: NSEvent) {
        if isShowingInlineConfirmation {
            cancelInlineConfirmation()
        } else if isEditingExactSize {
            cancelExactSizeInput()
        } else if activeTextField != nil {
            cancelActiveText()
        } else {
            onCancel?()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(for: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let prev = lastMagnifierCursorPoint, hypot(point.x - prev.x, point.y - prev.y) > 0.01 {
            magnifierPixelOffsetX = 0
            magnifierPixelOffsetY = 0
        }
        lastMagnifierCursorPoint = point
        updateCursor(for: point)
        let overToolbar = isPointOverToolbar(point)
        if isMagnifierEnabled, !overToolbar, activeTextField == nil, !isInlineBarActive, dragMode == nil {
            refreshMagnifier(at: point)
        } else {
            magnifierView.isHidden = true
            _ = onMultiScreenMagnifierSync?(point)
        }
        updateHoveredAnnotation(at: point)
        updateHoveredSnap(at: point)
    }
}
