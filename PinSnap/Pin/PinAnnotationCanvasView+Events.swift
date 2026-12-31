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

    override func mouseDown(with event: NSEvent) {
        commitPendingOpacityChangeIfNeeded()
        if activeTextField != nil { commitActiveTextIfNeeded() }
        window?.makeFirstResponder(self)
        handleMouseDown(
            at: logicalPoint(from: event),
            clickCount: event.clickCount,
            isShiftPressed: event.modifierFlags.contains(.shift)
        )
    }

    func handleMouseDown(at point: CGPoint, clickCount: Int = 1, isShiftPressed: Bool = false) {
        toolbarView.dismissSubToolbar()
        let clamped = SelectionGeometry.clamp(point: point, to: logicalBounds)
        if activeTool == .select {
            handleSelectDown(at: clamped, clickCount: clickCount)
            return
        }
        if activeTool == .eraser {
            selectedAnnotationID = nil
            let baseline = history.annotations
            if let hitID = AnnotationEditing.hitTest(point: clamped, in: history.annotations) {
                history.previewRemove(id: hitID)
            }
            dragMode = .eraseAnnotations(baseline: baseline, lastPoint: clamped)
            needsDisplay = true
            return
        }
        if activeTool == .text {
            selectedAnnotationID = nil
            beginTextInput(at: clamped)
            return
        }
        if activeTool == .stepCounter {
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
            syncSessionHistoryState()
            needsDisplay = true
            return
        }
        selectedAnnotationID = nil
        dragMode = .drawAnnotation(
            tool: activeTool,
            start: clamped,
            current: clamped,
            points: [clamped],
            isShiftPressed: isShiftPressed
        )
        needsDisplay = true
    }

    private func handleSelectDown(at point: CGPoint, clickCount: Int) {
        let action = AnnotationSessionLogic.selectAction(
            at: point,
            clickCount: clickCount,
            selected: selectedAnnotation,
            items: history.annotations
        )
        switch action {
        case let .resize(id, handle, original):
            dragMode = .resizeAnnotation(
                id: id,
                handle: handle,
                original: original,
                baseline: history.annotations
            )
            toolbarView.dismissSubToolbar()
        case let .editText(item):
            dragMode = nil
            beginTextInput(at: point, editing: item)
            selectedAnnotationID = item.id
        case let .move(id, original):
            dragMode = .moveAnnotation(id: id, startPoint: point, original: original, baseline: history.annotations)
            selectedAnnotationID = id
            toolbarView.dismissSubToolbar()
            needsDisplay = true
        case .none:
            selectedAnnotationID = nil
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mode = dragMode else { return }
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
                with: AnnotationEditing.resized(original, handle: handle, to: point, in: logicalBounds)
            )
        }
        needsDisplay = true
    }

    override func mouseUp(with _: NSEvent) {
        switch dragMode {
        case let .drawAnnotation(tool, start, current, points, isShift):
            if let item = makeAnnotationItem(
                tool: tool,
                start: start,
                end: current,
                points: points,
                isShiftPressed: isShift
            ) {
                history.append(item)
                syncSessionHistoryState()
            }
        case let .eraseAnnotations(baseline, _),
             let .moveAnnotation(_, _, _, baseline),
             let .resizeAnnotation(_, _, _, baseline):
            history.commitChange(previousAnnotations: baseline)
            syncSessionHistoryState()
        case nil:
            break
        }
        dragMode = nil
        if activeTool == .select, selectedAnnotation != nil, activeTextField == nil {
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
            if toolbarView.dismissSubToolbarIfNeeded() { return true }
            onCancel?()
            return true
        case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter:
            onConfirm?()
            return true
        case kVK_Delete, kVK_ForwardDelete:
            deleteSelectedAnnotation()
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
}
