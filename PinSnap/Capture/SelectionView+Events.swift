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
        if activeTextField != nil { commitActiveTextIfNeeded() }
        window?.makeFirstResponder(self)
        mouseDownPoint = point
        didDragSinceMouseDown = false
        handleMouseDown(at: point, clickCount: clickCount, isShiftPressed: isShiftPressed)
        notifySceneSync()
    }

    func handleMouseDown(at point: CGPoint, clickCount: Int = 1, isShiftPressed: Bool = false) {
        if let current = selectionRect,
           handleActiveToolMouseDown(at: point, in: current, isShiftPressed: isShiftPressed) { return }
        guard let current = selectionRect else {
            beginNewSelection(at: point)
            return
        }
        if activeTool == .select, handleSelectAnnotationMouseDown(at: point, clickCount: clickCount) {
            return
        }
        selectedAnnotationID = nil
        handleSelectionRectMouseDown(at: point, current: current, clickCount: clickCount)
    }

    private func handleActiveToolMouseDown(
        at point: CGPoint,
        in current: CGRect,
        isShiftPressed: Bool
    ) -> Bool {
        guard current.contains(point), activeTool != .select else { return false }
        if activeTool == .eraser {
            selectedAnnotationID = nil
            let baseline = history.annotations
            if let hitID = AnnotationEditing.hitTest(point: point, in: history.annotations) {
                history.previewRemove(id: hitID)
            }
            beginDragInteraction(.eraseAnnotations(baseline: baseline, lastPoint: point))
            return true
        }
        if activeTool == .text {
            selectedAnnotationID = nil
            beginTextInput(at: point)
            return true
        }
        if activeTool == .stepCounter {
            let clamped = SelectionGeometry.clamp(point: point, to: interactionBounds)
            history.append(AnnotationItem(
                kind: .stepCounter(
                    center: clamped,
                    number: history.nextStepNumber,
                    radius: AnnotationEditing.defaultStepRadius
                ),
                color: activeColor,
                lineWidth: activeLineWidth,
                opacity: activeOpacity
            ))
            syncToolbarHistoryState()
            needsDisplay = true
            return true
        }
        selectedAnnotationID = nil
        beginDragInteraction(
            .drawAnnotation(
                tool: activeTool,
                start: point,
                current: point,
                points: [point],
                isShiftPressed: isShiftPressed
            )
        )
        return true
    }

    private func handleSelectAnnotationMouseDown(at point: CGPoint, clickCount: Int) -> Bool {
        if let selected = selectedAnnotation {
            if let handle = AnnotationEditing.hitTestHandle(at: point, for: selected) {
                beginDragInteraction(.resizeAnnotation(
                    id: selected.id,
                    handle: handle,
                    original: selected,
                    baseline: history.annotations
                ))
                return true
            }
        }
        guard let hitID = AnnotationEditing.hitTest(point: point, in: history.annotations),
              let hitItem = history.annotations.first(where: { $0.id == hitID })
        else { return false }

        selectedAnnotationID = hitID
        if clickCount >= 2, case .text = hitItem.kind {
            dragMode = nil
            beginTextInput(at: point, editing: hitItem)
            return true
        }
        beginDragInteraction(
            .moveAnnotation(id: hitID, startMouse: point, original: hitItem, baseline: history.annotations),
            cursorPoint: point
        )
        return true
    }

    private func handleSelectionRectMouseDown(at point: CGPoint, current: CGRect, clickCount: Int) {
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

    private func beginDragInteraction(_ mode: DragMode, cursorPoint: CGPoint? = nil) {
        dragMode = mode
        toolbarView.isHidden = true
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
        if let start = mouseDownPoint, hypot(point.x - start.x, point.y - start.y) >= 3 {
            didDragSinceMouseDown = true
        }
        applyDrag(mode, at: point, isShiftPressed: isShiftPressed)
        updateCursor(for: point)
        notifySceneSync()
    }

    private func unifiedPoint(from event: NSEvent) -> CGPoint {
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
        switch mode {
        case let .drawAnnotation(tool, start, _, points, _):
            var updated = points
            if tool == .freehand || tool == .highlighter { updated.append(point) }
            dragMode = .drawAnnotation(
                tool: tool,
                start: start,
                current: point,
                points: updated,
                isShiftPressed: isShiftPressed
            )
        case let .eraseAnnotations(baseline, lastPoint):
            eraseAlongSegment(from: lastPoint, to: point)
            dragMode = .eraseAnnotations(baseline: baseline, lastPoint: point)
        case let .moveAnnotation(id, startMouse, original, _):
            let delta = CGPoint(x: point.x - startMouse.x, y: point.y - startMouse.y)
            history.previewReplace(id: id, with: AnnotationEditing.moved(original, by: delta, in: activeBounds))
        case let .resizeAnnotation(id, handle, original, _):
            history.previewReplace(
                id: id,
                with: AnnotationEditing.resized(original, handle: handle, to: point, in: activeBounds)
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
        let distance = hypot(end.x - start.x, end.y - start.y)
        let steps = max(1, Int(ceil(distance / 4)))
        for step in 0 ... steps {
            let ratio = CGFloat(step) / CGFloat(steps)
            let sample = CGPoint(x: start.x + (end.x - start.x) * ratio, y: start.y + (end.y - start.y) * ratio)
            if let hitID = AnnotationEditing.hitTest(point: sample, in: history.annotations) {
                history.previewRemove(id: hitID)
            }
        }
    }

    func minSelectionPointSize() -> CGSize {
        let activeScreen = replayState?.baseRect.size ?? screenSize
        let activePixels = replayState.map {
            CGSize(width: $0.entry.croppedBaseImage.width, height: $0.entry.croppedBaseImage.height)
        } ?? imagePixelSize
        return CGSize(
            width: CoordinateConverter.pointDelta(
                forPixelDelta: 2,
                imagePixels: activePixels.width,
                screenPoints: activeScreen.width
            ),
            height: CoordinateConverter.pointDelta(
                forPixelDelta: 2,
                imagePixels: activePixels.height,
                screenPoints: activeScreen.height
            )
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

    private func finishAnnotationDragIfNeeded() -> Bool {
        switch dragMode {
        case let .drawAnnotation(tool, start, current, points, isShiftPressed):
            if let item = makeAnnotationItem(
                tool: tool,
                start: start,
                end: current,
                points: points,
                isShiftPressed: isShiftPressed
            ) {
                history.append(item)
                syncToolbarHistoryState()
            }
        case let .eraseAnnotations(baseline, _),
             let .moveAnnotation(_, _, _, baseline),
             let .resizeAnnotation(_, _, _, baseline):
            history.commitChange(previousAnnotations: baseline)
            syncToolbarHistoryState()
        default:
            return false
        }
        dragMode = nil
        layoutToolbar()
        needsDisplay = true
        return true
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
        updateHoveredSnap(at: point)
    }
}
