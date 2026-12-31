import AppKit

extension SelectionView {
    func handleMouseDown(at point: CGPoint, clickCount: Int = 1, isShiftPressed: Bool = false) {
        let annotationPoint = contentSourcePointForInteraction(atDisplayPoint: point)
        guard let current = selectionRect else {
            beginNewSelection(at: point)
            return
        }
        if current.contains(point) {
            if activeTool != .eraser, handleSelectedAnnotationMouseDown(at: annotationPoint, clickCount: clickCount) {
                return
            }
            if activeTool == .select {
                if handleSelectAnnotationMouseDown(at: annotationPoint, clickCount: clickCount) { return }
                selectedAnnotationID = nil
                handleSelectionRectMouseDown(at: point, current: current, clickCount: clickCount)
                return
            }
            if handleActiveToolMouseDown(
                at: annotationPoint,
                isShiftPressed: isShiftPressed,
                clickCount: clickCount
            ) { return }
        }
        selectedAnnotationID = nil
        handleSelectionRectMouseDown(at: point, current: current, clickCount: clickCount)
    }

    /// Direct editing always wins for the currently selected annotation, regardless of which draw tool is active.
    private func handleSelectedAnnotationMouseDown(at point: CGPoint, clickCount: Int) -> Bool {
        guard let selected = selectedAnnotation else { return false }
        let zoomScale = contentScaleFactor
        if let handle = AnnotationEditing.hitTestHandle(
            at: point,
            for: selected,
            hitRadius: AnnotationSessionLogic.defaultHandleHitRadius / zoomScale
        ) {
            beginDragInteraction(.resizeAnnotation(
                id: selected.id,
                handle: handle,
                original: selected,
                baseline: history.annotations
            ))
            return true
        }
        let tolerance = AnnotationSessionLogic.defaultHitTolerance / zoomScale
        guard AnnotationEditing.hitTest(point: point, in: [selected], tolerance: tolerance) != nil else {
            return false
        }
        if clickCount >= 2, case .text = selected.kind {
            dragMode = nil
            beginTextInput(at: point, editing: selected)
            selectedAnnotationID = selected.id
            return true
        }
        beginDragInteraction(
            .moveAnnotation(
                id: selected.id,
                startMouse: point,
                original: selected,
                baseline: history.annotations
            ),
            cursorPoint: point
        )
        selectedAnnotationID = selected.id
        return true
    }

    private func handleActiveToolMouseDown(
        at point: CGPoint,
        isShiftPressed: Bool,
        clickCount: Int
    ) -> Bool {
        guard activeTool != .select else { return false }
        switch activeTool {
        case .eraser:
            return handleEraserToolMouseDown(at: point)
        case .text:
            return handleTextToolMouseDown(at: point, clickCount: clickCount)
        case .stepCounter:
            return handleStepCounterToolMouseDown(at: point)
        default:
            return handleDrawToolMouseDown(at: point, isShiftPressed: isShiftPressed)
        }
    }

    private func handleEraserToolMouseDown(at point: CGPoint) -> Bool {
        selectedAnnotationID = nil
        let baseline = history.annotations
        if let hitID = annotationHitID(at: point) {
            history.previewRemove(id: hitID)
        }
        beginDragInteraction(.eraseAnnotations(baseline: baseline, lastPoint: point))
        return true
    }

    private func handleTextToolMouseDown(at point: CGPoint, clickCount: Int) -> Bool {
        if let hitID = annotationHitID(at: point), let item = history.annotations.first(where: { $0.id == hitID }) {
            selectedAnnotationID = hitID
            if clickCount >= 2, case .text = item.kind {
                beginTextInput(at: point, editing: item)
            }
            needsDisplay = true
            return true
        }
        selectedAnnotationID = nil
        beginTextInput(at: point)
        return true
    }

    private func handleStepCounterToolMouseDown(at point: CGPoint) -> Bool {
        if let hitID = annotationHitID(at: point) {
            selectedAnnotationID = hitID
            needsDisplay = true
            return true
        }
        selectedAnnotationID = nil
        let clamped = SelectionGeometry.clamp(point: point, to: interactionBounds)
        let item = AnnotationItem(
            kind: .stepCounter(
                center: clamped,
                number: history.nextStepNumber,
                radius: AnnotationEditing.defaultStepRadius
            ),
            color: activeColor,
            lineWidth: activeLineWidth,
            opacity: activeOpacity
        )
        history.append(item)
        selectedAnnotationID = item.id
        syncSessionHistoryState()
        layoutToolbar()
        needsDisplay = true
        return true
    }

    private func handleDrawToolMouseDown(at point: CGPoint, isShiftPressed: Bool) -> Bool {
        pendingSelectAnnotationID = annotationHitID(at: point)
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
        let zoomScale = contentScaleFactor
        let action = AnnotationSessionLogic.selectAction(
            at: point,
            clickCount: clickCount,
            selected: selectedAnnotation,
            items: history.annotations,
            tolerance: 6 / zoomScale,
            handleHitRadius: 7 / zoomScale
        )
        switch action {
        case let .resize(id, handle, original):
            beginDragInteraction(.resizeAnnotation(
                id: id,
                handle: handle,
                original: original,
                baseline: history.annotations
            ))
            return true
        case let .editText(item):
            dragMode = nil
            beginTextInput(at: point, editing: item)
            selectedAnnotationID = item.id
            return true
        case let .move(id, original):
            beginDragInteraction(
                .moveAnnotation(id: id, startMouse: point, original: original, baseline: history.annotations),
                cursorPoint: point
            )
            selectedAnnotationID = id
            return true
        case .none:
            return false
        }
    }

    private func annotationHitID(at point: CGPoint) -> UUID? {
        AnnotationEditing.hitTest(
            point: point,
            in: history.annotations,
            tolerance: 6 / contentScaleFactor
        )
    }

    func finishAnnotationDragIfNeeded() -> Bool {
        var selectedNewID: UUID?
        switch dragMode {
        case let .drawAnnotation(tool, start, current, points, isShiftPressed):
            if !didDragSinceMouseDown, let pending = pendingSelectAnnotationID {
                pendingSelectAnnotationID = nil
                dragMode = nil
                selectedAnnotationID = pending
                layoutToolbar()
                needsDisplay = true
                return true
            }
            pendingSelectAnnotationID = nil
            if let item = makeAnnotationItem(
                tool: tool,
                start: start,
                end: current,
                points: points,
                isShiftPressed: isShiftPressed
            ) {
                history.append(item)
                selectedNewID = item.id
            } else if !didDragSinceMouseDown {
                selectedAnnotationID = nil
            }
        case let .eraseAnnotations(baseline, _),
             let .moveAnnotation(_, _, _, baseline),
             let .resizeAnnotation(_, _, _, baseline):
            history.commitChange(previousAnnotations: baseline)
        default:
            return false
        }
        dragMode = nil
        if let selectedNewID {
            selectedAnnotationID = selectedNewID
        }
        syncSessionHistoryState()
        layoutToolbar()
        needsDisplay = true
        return true
    }

    func updateHoveredAnnotation(at point: CGPoint) {
        let next: UUID?
        let canHover = dragMode == nil && activeTextField == nil && !isInlineBarActive && !isPointOverToolbar(point)
        if canHover, let selection = selectionRect, selection.contains(point) {
            let annotationPoint = contentSourcePointForInteraction(atDisplayPoint: point)
            let hitID = annotationHitID(at: annotationPoint)
            next = hitID == selectedAnnotationID ? nil : hitID
        } else {
            next = nil
        }
        if next != hoveredAnnotationID {
            hoveredAnnotationID = next
            needsDisplay = true
        }
    }
}
