import AppKit
import Carbon.HIToolbox

extension SelectionView {
    override func mouseDown(with event: NSEvent) {
        commitPendingOpacityChangeIfNeeded()
        let point = convert(event.locationInWindow, from: nil)
        if isShowingInlineConfirmation {
            if let barFrame = inlineConfirmBar?.frame, !barFrame.contains(point) {
                cancelInlineConfirmation()
            }
            return
        }
        if isEditingExactSize {
            if let editorFrame = exactSizeEditorView?.frame, editorFrame.contains(point) {
                return
            }
            if !commitExactSizeInput() { cancelExactSizeInput() }
            return
        }
        if !toolbarView.isHidden, toolbarView.frame.contains(point) { return }
        if activeTextField != nil { commitActiveTextIfNeeded() }
        window?.makeFirstResponder(self)
        mouseDownPoint = point
        didDragSinceMouseDown = false
        handleMouseDown(at: point, clickCount: event.clickCount)
    }

    func handleMouseDown(at point: CGPoint, clickCount: Int = 1) {
        if let current = selectionRect, handleActiveToolMouseDown(at: point, in: current) {
            return
        }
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

    private func handleActiveToolMouseDown(at point: CGPoint, in current: CGRect) -> Bool {
        guard current.contains(point), activeTool != .select else { return false }
        if activeTool == .text {
            selectedAnnotationID = nil
            beginTextInput(at: point)
            return true
        }
        if activeTool == .stepCounter {
            let clamped = SelectionGeometry.clamp(point: point, to: bounds)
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
        beginDragInteraction(.drawAnnotation(tool: activeTool, start: point, current: point, points: [point]))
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
        guard let mode = dragMode else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let start = mouseDownPoint, hypot(point.x - start.x, point.y - start.y) >= 3 {
            didDragSinceMouseDown = true
        }
        applyDrag(mode, at: point)
        updateCursor(for: point)
        needsDisplay = true
    }

    private func applyDrag(_ mode: DragMode, at point: CGPoint) {
        switch mode {
        case let .newSelection(start):
            if didDragSinceMouseDown {
                hoveredSnapRect = nil
                selectionRect = SelectionGeometry.makeRect(from: start, to: point, in: bounds)
            }
        case let .move(startMouse, originalRect):
            let proposed = CGPoint(
                x: originalRect.origin.x + (point.x - startMouse.x),
                y: originalRect.origin.y + (point.y - startMouse.y)
            )
            selectionRect = SelectionGeometry.move(rect: originalRect, proposedOrigin: proposed, in: bounds)
        case let .resize(handle, originalRect):
            selectionRect = SelectionGeometry.resize(
                rect: originalRect,
                handle: handle,
                to: point,
                in: bounds,
                minSize: minSelectionPointSize(),
                aspectRatio: aspectRatio
            )
        case let .drawAnnotation(tool, start, _, points):
            var updated = points
            if tool == .freehand { updated.append(point) }
            dragMode = .drawAnnotation(tool: tool, start: start, current: point, points: updated)
        case let .moveAnnotation(id, startMouse, original, _):
            let delta = CGPoint(x: point.x - startMouse.x, y: point.y - startMouse.y)
            history.previewReplace(id: id, with: AnnotationEditing.moved(original, by: delta, in: bounds))
        case let .resizeAnnotation(id, handle, original, _):
            history.previewReplace(
                id: id,
                with: AnnotationEditing.resized(original, handle: handle, to: point, in: bounds)
            )
        }
    }

    func minSelectionPointSize() -> CGSize {
        CGSize(
            width: CoordinateConverter.pointDelta(
                forPixelDelta: 2,
                imagePixels: imagePixelSize.width,
                screenPoints: screenSize.width
            ),
            height: CoordinateConverter.pointDelta(
                forPixelDelta: 2,
                imagePixels: imagePixelSize.height,
                screenPoints: screenSize.height
            )
        )
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPoint = nil
            didDragSinceMouseDown = false
        }
        if case let .drawAnnotation(tool, start, current, points) = dragMode {
            if let item = makeAnnotationItem(tool: tool, start: start, end: current, points: points) {
                history.append(item)
                syncToolbarHistoryState()
            }
            dragMode = nil
            layoutToolbar()
            needsDisplay = true
            return
        }
        if case let .moveAnnotation(_, _, _, baseline) = dragMode {
            history.commitChange(previousAnnotations: baseline)
            syncToolbarHistoryState()
            dragMode = nil
            layoutToolbar()
            needsDisplay = true
            return
        }
        if case let .resizeAnnotation(_, _, _, baseline) = dragMode {
            history.commitChange(previousAnnotations: baseline)
            syncToolbarHistoryState()
            dragMode = nil
            layoutToolbar()
            needsDisplay = true
            return
        }
        if case .newSelection = dragMode, !didDragSinceMouseDown {
            let releasePoint = convert(event.locationInWindow, from: nil)
            let snap = hoveredSnapRect
                ?? WindowSnappingService.hitTestCandidate(at: releasePoint, in: windowCandidates)
            if let snap {
                selectionRect = snap
                hoveredSnapRect = nil
            }
        }
        if !hasValidSelection { selectionRect = nil }
        dragMode = nil
        updateCursor(for: convert(event.locationInWindow, from: nil))
        layoutToolbar()
        needsDisplay = true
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
        updateCursor(for: point)
        let overToolbar = !toolbarView.isHidden && toolbarView.frame.contains(point)
        if isMagnifierEnabled, !overToolbar, activeTextField == nil, !isInlineBarActive, dragMode == nil {
            magnifierView.update(forLocalPoint: point, in: bounds)
        } else {
            magnifierView.isHidden = true
        }
        updateHoveredSnap(at: point)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard activeTextField == nil, !isInlineBarActive else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "z" {
            performUndo()
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            performRedo()
            return true
        }
        if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "s" {
            onSavePNG?()
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "e" {
            beginExactSizeInput()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard activeTextField == nil else {
            super.scrollWheel(with: event)
            return
        }
        let targetTool = selectedAnnotation.map { AnnotationEditing.tool(for: $0) } ?? activeTool
        guard targetTool.usesOpacity else {
            super.scrollWheel(with: event)
            return
        }
        let rawDelta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.008 : event.scrollingDeltaY * 0.05
        let hasDelta = abs(rawDelta) > 0.001
        guard let selected = selectedAnnotation else {
            guard hasDelta else { return }
            activeOpacity = clampedOpacity(activeOpacity + rawDelta)
            toolbarView.selectedOpacity = activeOpacity
            showOpacityHint(activeOpacity)
            return
        }
        guard hasDelta || event.phase == .ended || event.phase == .cancelled else { return }
        if opacityScrollBaseline == nil {
            opacityScrollBaseline = history.annotations
        }
        if hasDelta {
            let nextOpacity = clampedOpacity(selected.opacity + rawDelta)
            toolbarView.selectedOpacity = nextOpacity
            history.previewReplace(
                id: selected.id,
                with: AnnotationEditing.updatedStyle(selected, opacity: nextOpacity)
            )
            showOpacityHint(nextOpacity)
            needsDisplay = true
        }
        scheduleOpacityScrollCommit(for: event)
    }

    private func clampedOpacity(_ value: CGFloat) -> CGFloat {
        min(max(value, 0.1), 1.0)
    }

    private func showOpacityHint(_ opacity: CGFloat) {
        showHint("标注透明度：\(Int((opacity * 100).rounded()))%", duration: 0.9)
    }

    private func scheduleOpacityScrollCommit(for event: NSEvent) {
        opacityScrollCommitWorkItem?.cancel()
        opacityScrollCommitWorkItem = nil
        if event.phase == .ended || event.phase == .cancelled {
            commitPendingOpacityChangeIfNeeded()
            return
        }
        let workItem = DispatchWorkItem { [weak self] in
            self?.commitPendingOpacityChangeIfNeeded()
        }
        opacityScrollCommitWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    override func keyDown(with event: NSEvent) {
        let hasAnyColorModifier = !event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        switch Int(event.keyCode) {
        case kVK_Escape:
            handleEscapeKey()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            handleReturnKey()
        case kVK_ANSI_C where !hasAnyColorModifier && activeTextField == nil && !isInlineBarActive:
            handleColorPickKey()
        case kVK_ANSI_U where !hasAnyColorModifier && activeTextField == nil && !isInlineBarActive:
            toggleSizeUnit()
        case kVK_Delete, kVK_ForwardDelete:
            if activeTextField == nil, !isInlineBarActive, selectedAnnotationID != nil {
                deleteSelectedAnnotation()
            } else {
                super.keyDown(with: event)
            }
        case kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow:
            guard !isInlineBarActive else {
                super.keyDown(with: event)
                return
            }
            moveSelectionWithArrow(keyCode: event.keyCode, isShiftPressed: event.modifierFlags.contains(.shift))
        default:
            super.keyDown(with: event)
        }
    }
}
