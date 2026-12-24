import AppKit
import Carbon.HIToolbox

extension SelectionView {
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !toolbarView.isHidden, toolbarView.frame.contains(point) { return }
        if activeTextField != nil { commitActiveTextIfNeeded() }
        window?.makeFirstResponder(self)
        mouseDownPoint = point
        didDragSinceMouseDown = false
        handleMouseDown(at: point, clickCount: event.clickCount)
    }

    func handleMouseDown(at point: CGPoint, clickCount: Int = 1) {
        if activeTool == .text, let current = selectionRect, current.contains(point) {
            beginTextInput(at: point)
            return
        }
        if activeTool != .select, let current = selectionRect, current.contains(point) {
            dragMode = .drawAnnotation(tool: activeTool, start: point, current: point, points: [point])
            toolbarView.isHidden = true
            magnifierView.isHidden = true
            needsDisplay = true
            return
        }
        guard let current = selectionRect else {
            beginNewSelection(at: point)
            return
        }
        if let handle = SelectionGeometry.hitTestHandle(at: point, in: current) {
            dragMode = .resize(handle: handle, originalRect: current)
            toolbarView.isHidden = true
            magnifierView.isHidden = true
            needsDisplay = true
        } else if current.contains(point) {
            if clickCount >= 2 {
                dragMode = nil
                onConfirmCopy?()
                return
            }
            dragMode = .move(startMouse: point, originalRect: current)
            toolbarView.isHidden = true
            magnifierView.isHidden = true
            needsDisplay = true
        } else {
            beginNewSelection(at: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mode = dragMode else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let start = mouseDownPoint, hypot(point.x - start.x, point.y - start.y) >= 3 {
            didDragSinceMouseDown = true
        }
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
            let minSize = CGSize(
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
            selectionRect = SelectionGeometry.resize(
                rect: originalRect,
                handle: handle,
                to: point,
                in: bounds,
                minSize: minSize
            )
        case let .drawAnnotation(tool, start, _, points):
            var updated = points
            if tool == .freehand { updated.append(point) }
            dragMode = .drawAnnotation(tool: tool, start: start, current: point, points: updated)
        }
        needsDisplay = true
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
        if case .newSelection = dragMode, !didDragSinceMouseDown, let snap = hoveredSnapRect {
            selectionRect = snap
            hoveredSnapRect = nil
            pendingSnapRect = nil
        }
        if !hasValidSelection { selectionRect = nil }
        dragMode = nil
        updateCursor(for: convert(event.locationInWindow, from: nil))
        layoutToolbar()
        needsDisplay = true
    }

    override func rightMouseDown(with _: NSEvent) {
        if activeTextField != nil {
            cancelActiveText()
        } else {
            onCancel?()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateCursor(for: point)
        let overToolbar = !toolbarView.isHidden && toolbarView.frame.contains(point)
        if isMagnifierEnabled, !overToolbar, activeTextField == nil, dragMode == nil {
            magnifierView.update(forLocalPoint: point, in: bounds)
        } else {
            magnifierView.isHidden = true
        }
        if selectionRect == nil, !windowCandidates.isEmpty {
            let candidate = WindowSnappingService.hitTestCandidate(at: point, in: windowCandidates)
            if candidate != pendingSnapRect {
                pendingSnapRect = candidate
                snapHoverGeneration += 1
                let generation = snapHoverGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                    guard let self, snapHoverGeneration == generation, selectionRect == nil else { return }
                    hoveredSnapRect = pendingSnapRect
                    needsDisplay = true
                }
            }
        } else if hoveredSnapRect != nil || pendingSnapRect != nil {
            hoveredSnapRect = nil
            pendingSnapRect = nil
            needsDisplay = true
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard activeTextField == nil else { return super.performKeyEquivalent(with: event) }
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
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let hasAnyColorModifier = !event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        switch Int(event.keyCode) {
        case kVK_Escape:
            if activeTextField != nil {
                cancelActiveText()
            } else {
                onCancel?()
            }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if activeTextField != nil {
                commitActiveTextIfNeeded()
            } else {
                onConfirmCopy?()
            }
        case kVK_ANSI_C where !hasAnyColorModifier && activeTextField == nil:
            handleColorPickKey()
        case kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow:
            moveSelectionWithArrow(keyCode: event.keyCode, isShiftPressed: event.modifierFlags.contains(.shift))
        default:
            super.keyDown(with: event)
        }
    }
}
