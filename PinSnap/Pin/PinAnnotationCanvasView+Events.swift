import AppKit
import Carbon.HIToolbox

extension PinAnnotationCanvasView {
    func bindToolbar() {
        sessionBindSharedToolbar()
        toolbarView.onCancel = { [weak self] in self?.onCancel?() }
        toolbarView.onPreferredSizeDidChange = { [weak self] in self?.onToolbarSizeDidChange?() }
        toolbarView.onConfirmCopy = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onConfirm?()
        }
    }

    var annotationViewScale: CGFloat {
        max(sessionTextViewScale, 0.01)
    }

    var hitTolerance: CGFloat {
        AnnotationSessionLogic.defaultHitTolerance / annotationViewScale
    }

    var handleHitRadius: CGFloat {
        AnnotationSessionLogic.defaultHandleHitRadius / annotationViewScale
    }

    override func mouseDown(with event: NSEvent) {
        commitPendingOpacityChangeIfNeeded()
        if activeTextField != nil { commitActiveTextIfNeeded() }
        window?.makeFirstResponder(self)
        mouseDownViewPoint = convert(event.locationInWindow, from: nil)
        didDragSinceMouseDown = false
        handleMouseDown(
            at: logicalPoint(from: event),
            clickCount: event.clickCount,
            isShiftPressed: event.modifierFlags.contains(.shift)
        )
    }

    func handleMouseDown(at point: CGPoint, clickCount: Int = 1, isShiftPressed: Bool = false) {
        didDragSinceMouseDown = false
        toolbarView.hideTransientOverlaysForInteraction()
        hoveredAnnotationID = nil
        let clamped = SelectionGeometry.clamp(point: point, to: logicalBounds)
        if activeTool != .eraser, handleSelectedAnnotationMouseDown(at: clamped, clickCount: clickCount) {
            needsDisplay = true
            return
        }
        if activeTool == .select {
            handleSelectDown(at: clamped, clickCount: clickCount)
            return
        }
        switch activeTool {
        case .eraser:
            handleEraserMouseDown(at: clamped)
        case .text:
            handleTextToolMouseDown(at: clamped, clickCount: clickCount)
        case .stepCounter:
            handleStepCounterMouseDown(at: clamped)
        default:
            handleDrawToolMouseDown(at: clamped, isShiftPressed: isShiftPressed)
        }
    }

    private func handleEraserMouseDown(at point: CGPoint) {
        selectedAnnotationID = nil
        let baseline = history.annotations
        if let hitID = annotationHitID(at: point) {
            history.previewRemove(id: hitID)
        }
        dragMode = .eraseAnnotations(baseline: baseline, lastPoint: point)
        needsDisplay = true
    }

    private func handleTextToolMouseDown(at point: CGPoint, clickCount: Int) {
        if let hitID = annotationHitID(at: point), let item = history.annotations.first(where: { $0.id == hitID }) {
            selectedAnnotationID = hitID
            if clickCount >= 2, case .text = item.kind {
                beginTextInput(at: point, editing: item)
            }
            needsDisplay = true
            return
        }
        selectedAnnotationID = nil
        beginTextInput(at: point)
    }

    private func handleStepCounterMouseDown(at point: CGPoint) {
        if let hitID = annotationHitID(at: point) {
            selectedAnnotationID = hitID
            needsDisplay = true
            return
        }
        selectedAnnotationID = nil
        let item = AnnotationItem(
            kind: .stepCounter(
                center: point,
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
        needsDisplay = true
    }

    private func handleDrawToolMouseDown(at point: CGPoint, isShiftPressed: Bool) {
        pendingSelectAnnotationID = annotationHitID(at: point)
        selectedAnnotationID = nil
        dragMode = .drawAnnotation(
            tool: activeTool,
            start: point,
            current: point,
            points: [point],
            isShiftPressed: isShiftPressed
        )
        needsDisplay = true
    }

    private func annotationHitID(at point: CGPoint) -> UUID? {
        AnnotationEditing.hitTest(point: point, in: history.annotations, tolerance: hitTolerance)
    }

    private func handleSelectedAnnotationMouseDown(at point: CGPoint, clickCount: Int) -> Bool {
        guard let selected = selectedAnnotation else { return false }
        if let handle = AnnotationEditing.hitTestHandle(at: point, for: selected, hitRadius: handleHitRadius) {
            dragMode = .resizeAnnotation(
                id: selected.id,
                handle: handle,
                original: selected,
                baseline: history.annotations
            )
            return true
        }
        guard AnnotationEditing.hitTest(point: point, in: [selected], tolerance: hitTolerance) != nil else {
            return false
        }
        if clickCount >= 2, case .text = selected.kind {
            dragMode = nil
            beginTextInput(at: point, editing: selected)
            selectedAnnotationID = selected.id
            return true
        }
        dragMode = .moveAnnotation(
            id: selected.id,
            startPoint: point,
            original: selected,
            baseline: history.annotations
        )
        selectedAnnotationID = selected.id
        return true
    }

    private func handleSelectDown(at point: CGPoint, clickCount: Int) {
        let action = AnnotationSessionLogic.selectAction(
            at: point,
            clickCount: clickCount,
            selected: selectedAnnotation,
            items: history.annotations,
            tolerance: hitTolerance,
            handleHitRadius: handleHitRadius
        )
        switch action {
        case let .resize(id, handle, original):
            dragMode = .resizeAnnotation(
                id: id,
                handle: handle,
                original: original,
                baseline: history.annotations
            )
        case let .editText(item):
            dragMode = nil
            beginTextInput(at: point, editing: item)
            selectedAnnotationID = item.id
        case let .move(id, original):
            dragMode = .moveAnnotation(id: id, startPoint: point, original: original, baseline: history.annotations)
            selectedAnnotationID = id
            needsDisplay = true
        case .none:
            selectedAnnotationID = nil
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mode = dragMode else { return }
        let viewPoint = convert(event.locationInWindow, from: nil)
        if let start = mouseDownViewPoint, AnnotationSessionLogic.exceedsDragThreshold(from: start, to: viewPoint) {
            didDragSinceMouseDown = true
        }
        let point = SelectionGeometry.clamp(point: logicalPoint(from: event), to: logicalBounds)
        let isShift = event.modifierFlags.contains(.shift)
        switch mode {
        case let .drawAnnotation(tool, start, _, points, _):
            let updated = AnnotationSessionLogic.drawPoints(tool: tool, existing: points, next: point)
            dragMode = .drawAnnotation(
                tool: tool,
                start: start,
                current: point,
                points: updated,
                isShiftPressed: isShift
            )
        case let .eraseAnnotations(baseline, lastPoint):
            AnnotationSessionLogic.eraseAlongSegment(from: lastPoint, to: point, history: &history)
            dragMode = .eraseAnnotations(baseline: baseline, lastPoint: point)
        case let .moveAnnotation(id, startPoint, original, _):
            let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
            history.previewReplace(id: id, with: AnnotationEditing.moved(original, by: delta, in: logicalBounds))
        case let .resizeAnnotation(id, handle, original, _):
            history.previewReplace(
                id: id,
                with: AnnotationEditing.resized(
                    original,
                    handle: handle,
                    to: point,
                    in: logicalBounds,
                    lockAspectRatio: isShift
                )
            )
        }
        needsDisplay = true
    }

    override func mouseUp(with _: NSEvent) {
        defer {
            mouseDownViewPoint = nil
            didDragSinceMouseDown = false
        }
        switch dragMode {
        case let .drawAnnotation(tool, start, current, points, isShift):
            if !didDragSinceMouseDown, let pending = pendingSelectAnnotationID {
                pendingSelectAnnotationID = nil
                dragMode = nil
                selectedAnnotationID = pending
            } else {
                pendingSelectAnnotationID = nil
                var selectedNewID: UUID?
                if let item = makeAnnotationItem(
                    tool: tool,
                    start: start,
                    end: current,
                    points: points,
                    isShiftPressed: isShift
                ) {
                    history.append(item)
                    selectedNewID = item.id
                } else if !didDragSinceMouseDown {
                    selectedAnnotationID = nil
                }
                dragMode = nil
                if let selectedNewID {
                    selectedAnnotationID = selectedNewID
                    syncSessionHistoryState()
                }
            }
        case let .eraseAnnotations(baseline, _),
             let .moveAnnotation(_, _, _, baseline),
             let .resizeAnnotation(_, _, _, baseline):
            history.commitChange(previousAnnotations: baseline)
            syncSessionHistoryState()
            dragMode = nil
        case nil:
            break
        }
        if activeTextField == nil, selectedAnnotation != nil {
            toolbarView.presentInspectedAnnotationSubToolbarIfNeeded()
        }
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        if sessionHandleOpacityScrollWheel(with: event) { return }
        super.scrollWheel(with: event)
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

    func handleAnnotationKeyEvent(_ event: NSEvent) -> Bool {
        guard activeTextField == nil else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty else { return false }
        switch Int(event.keyCode) {
        case kVK_Escape:
            if selectedAnnotationID != nil {
                selectedAnnotationID = nil
                hoveredAnnotationID = nil
                needsDisplay = true
                return true
            }
            if toolbarView.dismissSubToolbarIfNeeded() { return true }
            onCancel?()
            return true
        case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter:
            onConfirm?()
            return true
        case kVK_Delete, kVK_ForwardDelete:
            deleteSelectedAnnotation()
            return true
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            nudgeSelectedAnnotation(keyCode: event.keyCode, isShiftPressed: event.modifierFlags.contains(.shift))
            return true
        default:
            return false
        }
    }

    override func keyDown(with event: NSEvent) {
        if handleAnnotationKeyEvent(event) { return }
        if activeTextField != nil { return }
        super.keyDown(with: event)
    }

    override func rightMouseDown(with _: NSEvent) {
        if activeTextField != nil {
            cancelActiveText()
        } else if selectedAnnotationID != nil {
            selectedAnnotationID = nil
            hoveredAnnotationID = nil
            needsDisplay = true
        } else if toolbarView.dismissSubToolbarIfNeeded() {
            return
        } else {
            onCancel?()
        }
    }

    func nudgeSelectedAnnotation(keyCode: UInt16, isShiftPressed: Bool) {
        let step: CGFloat = isShiftPressed ? 10 : 1
        sessionNudgeSelectedAnnotation(keyCode: keyCode, step: CGSize(width: step, height: step))
    }
}
