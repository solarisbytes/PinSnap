import AppKit
import Carbon.HIToolbox

extension PinAnnotationCanvasView {
    func bindToolbar() {
        toolbarView.onSelectTool = { [weak self] tool in
            guard let self else { return }
            commitActiveTextIfNeeded()
            activeTool = tool
            if tool != .select { selectedAnnotationID = nil }
            toolbarView.selectedOpacity = tool == .highlighter ? activeHighlighterOpacity : activeOpacity
            onToolbarSizeDidChange?()
        }
        toolbarView.onSelectColor = { [weak self] color in
            guard let self else { return }
            activeColor = color
            activeTextField?.textColor = color.nsColor
            persistPreferences()
            applyStyle { AnnotationEditing.updatedStyle($0, color: color) }
        }
        toolbarView.onSelectLineWidth = { [weak self] width in
            guard let self else { return }
            activeLineWidth = width
            persistPreferences()
            applyStyle { AnnotationEditing.updatedStyle($0, lineWidth: width) }
        }
        toolbarView.onSelectFontSize = { [weak self] fontSize in
            guard let self else { return }
            activeFontSize = fontSize
            updateActiveTextFieldFont(fontSize)
            persistPreferences()
            applyStyle { AnnotationEditing.updatedStyle($0, fontSize: fontSize) }
        }
        toolbarView.onSelectLineStyle = { [weak self] style in
            guard let self else { return }
            activeLineStyle = style
            persistPreferences()
            applyStyle { AnnotationEditing.updatedStyle($0, lineStyle: style) }
        }
        toolbarView.onSelectArrowStyle = { [weak self] style in
            guard let self else { return }
            activeArrowStyle = style
            persistPreferences()
            applyStyle { AnnotationEditing.updatedStyle($0, arrowStyle: style) }
        }
        toolbarView.onToggleShapeFilled = { [weak self] filled in
            guard let self else { return }
            activeShapeFilled = filled
            persistPreferences()
            applyStyle { AnnotationEditing.updatedStyle($0, isFilled: filled) }
        }
        bindToolbarSecondaryCallbacks()
    }

    private func bindToolbarSecondaryCallbacks() {
        toolbarView.onToggleTextBackground = { [weak self] in
            self?.updateTextStyle(isBackground: true, enabled: self?.toolbarView.isTextBackgroundEnabled ?? false)
        }
        toolbarView.onToggleTextStroke = { [weak self] in
            self?.updateTextStyle(isBackground: false, enabled: self?.toolbarView.isTextStrokeEnabled ?? false)
        }
        toolbarView.onSelectMagnifierShape = { [weak self] shape in
            guard let self else { return }
            activeMagnifierShape = shape
            persistPreferences()
            applyStyle { AnnotationEditing.updatedMagnifier($0, shape: shape, in: self.logicalBounds) }
        }
        toolbarView.onSelectMagnifierFactor = { [weak self] factor in
            guard let self else { return }
            activeMagnifierFactor = factor
            persistPreferences()
            applyStyle { AnnotationEditing.updatedMagnifier($0, magnification: factor, in: self.logicalBounds) }
        }
        toolbarView.onToggleMagnifierConnector = { [weak self] in
            guard let self else { return }
            let show = toolbarView.isMagnifierConnectorEnabled
            activeMagnifierConnectorEnabled = show
            persistPreferences()
            applyStyle { AnnotationEditing.updatedMagnifier($0, showConnector: show, in: self.logicalBounds) }
        }
        toolbarView.onResetStyles = { [weak self] in
            self?.resetStyles()
        }
        toolbarView.onUndo = { [weak self] in self?.performUndo() }
        toolbarView.onRedo = { [weak self] in self?.performRedo() }
        toolbarView.onCancel = { [weak self] in self?.onCancel?() }
        toolbarView.onConfirmCopy = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onConfirm?()
        }
    }

    private func resetStyles() {
        if let prefs = preferencesStore?.resetAnnotationDefaults() {
            activeColor = prefs.annotationColor
            activeLineWidth = prefs.lineWidth
            activeFontSize = prefs.fontSize
            activeOpacity = prefs.opacity
            activeHighlighterOpacity = prefs.highlighterOpacity
            activeLineStyle = prefs.lineStyle
            activeArrowStyle = prefs.arrowStyle
            activeShapeFilled = prefs.shapeFilled
            activeTextBackgroundEnabled = prefs.textBackgroundEnabled
            activeTextStrokeEnabled = prefs.textStrokeEnabled
            activeMagnifierShape = prefs.magnifierShape
            activeMagnifierFactor = prefs.magnifierFactor
            activeMagnifierConnectorEnabled = prefs.magnifierConnectorEnabled
        }
        syncToolbarFromActiveState()
        onToolbarSizeDidChange?()
    }

    private func updateTextStyle(isBackground: Bool, enabled: Bool) {
        guard let item = selectedAnnotation, case .text = item.kind else {
            if isBackground { activeTextBackgroundEnabled = enabled } else { activeTextStrokeEnabled = enabled }
            persistPreferences()
            return
        }
        let bgOn = isBackground ? enabled : (item.textStyle.backgroundColor != nil)
        let strokeOn = isBackground ? (item.textStyle.strokeWidth > 0) : enabled
        let style = currentTextStyle(backgroundEnabled: bgOn, strokeEnabled: strokeOn, baseColor: item.color)
        applyStyle { AnnotationEditing.updatedStyle($0, textStyle: style) }
    }

    private func applyStyle(_ transform: (AnnotationItem) -> AnnotationItem) {
        guard let item = selectedAnnotation else { return }
        if history.replace(id: item.id, with: transform(item)) {
            syncHistoryState()
            needsDisplay = true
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
            syncHistoryState()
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
        if let selected = selectedAnnotation, let handle = AnnotationEditing.hitTestHandle(at: point, for: selected) {
            dragMode = .resizeAnnotation(
                id: selected.id,
                handle: handle,
                original: selected,
                baseline: history.annotations
            )
            return
        }
        guard let hitID = AnnotationEditing.hitTest(point: point, in: history.annotations),
              let hitItem = history.annotations.first(where: { $0.id == hitID })
        else {
            selectedAnnotationID = nil
            needsDisplay = true
            return
        }
        selectedAnnotationID = hitID
        if clickCount >= 2, case .text = hitItem.kind {
            dragMode = nil
            beginTextInput(at: point, editing: hitItem)
            return
        }
        dragMode = .moveAnnotation(id: hitID, startPoint: point, original: hitItem, baseline: history.annotations)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mode = dragMode else { return }
        let point = SelectionGeometry.clamp(point: logicalPoint(from: event), to: logicalBounds)
        let isShift = event.modifierFlags.contains(.shift)
        switch mode {
        case let .drawAnnotation(tool, start, _, points, _):
            var updated = points
            if tool == .freehand || tool == .highlighter { updated.append(point) }
            dragMode = .drawAnnotation(
                tool: tool,
                start: start,
                current: point,
                points: updated,
                isShiftPressed: isShift
            )
        case let .eraseAnnotations(baseline, lastPoint):
            eraseSegment(from: lastPoint, to: point)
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

    private func eraseSegment(from start: CGPoint, to end: CGPoint) {
        let distance = hypot(end.x - start.x, end.y - start.y)
        let steps = max(1, Int(ceil(distance / 4)))
        for step in 0 ... steps {
            let ratio = CGFloat(step) / CGFloat(steps)
            let sample = CGPoint(
                x: start.x + (end.x - start.x) * ratio,
                y: start.y + (end.y - start.y) * ratio
            )
            if let hitID = AnnotationEditing.hitTest(point: sample, in: history.annotations) {
                history.previewRemove(id: hitID)
            }
        }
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
                syncHistoryState()
            }
        case let .eraseAnnotations(baseline, _),
             let .moveAnnotation(_, _, _, baseline),
             let .resizeAnnotation(_, _, _, baseline):
            history.commitChange(previousAnnotations: baseline)
            syncHistoryState()
        case nil:
            break
        }
        dragMode = nil
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard activeTextField == nil else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.008 : event.scrollingDeltaY * 0.05
        let hasDelta = abs(delta) > 0.001
        if let selected = selectedAnnotation, AnnotationEditing.tool(for: selected).usesOpacity {
            guard hasDelta || event.phase == .ended || event.phase == .cancelled else { return }
            if opacityScrollBaseline == nil { opacityScrollBaseline = history.annotations }
            if hasDelta {
                let next = AnnotationEditing.clampedOpacity(selected.opacity + delta)
                history.previewReplace(id: selected.id, with: AnnotationEditing.updatedStyle(selected, opacity: next))
                toolbarView.selectedOpacity = next
                needsDisplay = true
            }
            scheduleOpacityCommit(for: event)
        } else if activeTool == .highlighter {
            guard hasDelta else { return }
            activeHighlighterOpacity = AnnotationEditing.clampedOpacity(activeHighlighterOpacity + delta)
            toolbarView.selectedOpacity = activeHighlighterOpacity
            persistPreferences()
        } else if activeTool.usesOpacity {
            guard hasDelta else { return }
            activeOpacity = AnnotationEditing.clampedOpacity(activeOpacity + delta)
            toolbarView.selectedOpacity = activeOpacity
            persistPreferences()
        } else {
            super.scrollWheel(with: event)
        }
    }

    private func scheduleOpacityCommit(for event: NSEvent) {
        opacityScrollCommitWorkItem?.cancel()
        opacityScrollCommitWorkItem = nil
        if event.phase == .ended || event.phase == .cancelled {
            commitPendingOpacityChangeIfNeeded()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.commitPendingOpacityChangeIfNeeded()
        }
        opacityScrollCommitWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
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
