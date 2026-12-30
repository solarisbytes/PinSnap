import AppKit

extension AnnotationSessionHost where Self: NSView {
    func beginTextInput(at point: CGPoint, editing item: AnnotationItem? = nil) {
        removeActiveTextField()
        let fontSize: CGFloat
        let color: SRGBColor
        let origin: CGPoint
        let initialText: String
        if let item, case let .text(existingOrigin, content, existingSize) = item.kind {
            editingAnnotationID = item.id
            savedTextEditColor = activeColor
            savedTextEditFontSize = activeFontSize
            activeFontSize = existingSize
            activeColor = item.color
            fontSize = existingSize
            color = item.color
            origin = existingOrigin
            initialText = content
        } else {
            fontSize = activeFontSize
            color = activeColor
            origin = sessionNewTextOrigin(at: point, fontSize: activeFontSize)
            initialText = ""
        }
        activeTextOrigin = origin
        let displayFontSize = AnnotationEditing.textFieldFontSize(fontSize, viewScale: sessionTextViewScale)
        let placement = makeSessionTextFieldFrame(origin: origin, displayFontSize: displayFontSize)
        let field = NSTextField(frame: placement.frame)
        field.font = .systemFont(ofSize: displayFontSize, weight: .semibold)
        field.textColor = color.nsColor
        field.backgroundColor = HUDStyle.surfaceStrong.withAlphaComponent(0.7)
        field.isBordered = true
        field.focusRingType = .none
        field.stringValue = initialText
        field.placeholderString = L10n.tr("selection.text.placeholder")
        field.delegate = self
        placement.view.addSubview(field)
        activeTextField = field
        sessionPrepareForTextInput(at: point)
        let hostWindow = placement.view.window ?? window
        hostWindow?.makeKeyAndOrderFront(nil)
        hostWindow?.makeFirstResponder(field)
        sessionNotifyAnnotationsChanged()
    }

    func commitActiveTextIfNeeded() {
        guard let field = activeTextField, let origin = activeTextOrigin else { return }
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
            editor.unmarkText()
        }
        let raw = field.currentEditor()?.string ?? field.stringValue
        field.validateEditing()
        sessionFocusCanvasAfterText()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let editID = editingAnnotationID
        let savedColor = savedTextEditColor
        let savedSize = savedTextEditFontSize
        removeActiveTextField()
        if let editID, let existing = history.annotations.first(where: { $0.id == editID }) {
            if let savedColor { activeColor = savedColor }
            if let savedSize { activeFontSize = savedSize }
            if trimmed.isEmpty {
                history.remove(id: editID)
                selectedAnnotationID = nil
            } else {
                history.replace(id: editID, with: AnnotationEditing.updatedText(existing, content: trimmed))
            }
            syncSessionHistoryState()
        } else if !trimmed.isEmpty {
            history.append(AnnotationItem(
                kind: .text(origin: origin, content: trimmed, fontSize: activeFontSize),
                color: activeColor,
                lineWidth: activeLineWidth,
                opacity: activeOpacity,
                textStyle: currentTextStyle()
            ))
            syncSessionHistoryState()
        }
        sessionNotifyAnnotationsChanged()
    }

    func cancelActiveText() {
        if let savedColor = savedTextEditColor { activeColor = savedColor }
        if let savedSize = savedTextEditFontSize { activeFontSize = savedSize }
        removeActiveTextField()
        sessionFocusCanvasAfterText()
        sessionNotifyAnnotationsChanged()
    }

    func removeActiveTextField() {
        activeTextField?.delegate = nil
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        activeTextOrigin = nil
        editingAnnotationID = nil
        savedTextEditColor = nil
        savedTextEditFontSize = nil
    }

    func sessionHandleTextCommand(textView: NSTextView, commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelActiveText()
            return true
        }
        return false
    }

    func sessionHandleOpacityScrollWheel(with event: NSEvent) -> Bool {
        guard activeTextField == nil else { return false }
        let targetTool = selectedAnnotation.map { AnnotationEditing.tool(for: $0) } ?? activeTool
        guard targetTool.usesOpacity else { return false }
        let rawDelta = AnnotationSessionLogic.opacityDelta(
            scrollingDeltaY: event.scrollingDeltaY,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas
        )
        let hasDelta = abs(rawDelta) > 0.001
        guard let selected = selectedAnnotation else {
            guard hasDelta else { return true }
            sessionAdjustDefaultOpacity(delta: rawDelta, for: targetTool)
            return true
        }
        guard hasDelta || event.phase == .ended || event.phase == .cancelled else { return true }
        if opacityScrollBaseline == nil {
            opacityScrollBaseline = history.annotations
        }
        if hasDelta {
            let next = AnnotationEditing.clampedOpacity(selected.opacity + rawDelta)
            toolbarView.selectedOpacity = next
            history.previewReplace(id: selected.id, with: AnnotationEditing.updatedStyle(selected, opacity: next))
            sessionShowOpacityHint(next)
            needsDisplay = true
        }
        scheduleSessionOpacityCommit(for: event)
        return true
    }

    private func sessionAdjustDefaultOpacity(delta: CGFloat, for targetTool: AnnotationTool) {
        if targetTool == .highlighter {
            activeHighlighterOpacity = AnnotationEditing.clampedOpacity(activeHighlighterOpacity + delta)
            toolbarView.selectedOpacity = activeHighlighterOpacity
            sessionShowOpacityHint(activeHighlighterOpacity)
        } else {
            activeOpacity = AnnotationEditing.clampedOpacity(activeOpacity + delta)
            toolbarView.selectedOpacity = activeOpacity
            sessionShowOpacityHint(activeOpacity)
        }
        sessionPersistStylePreferences()
    }

    private func scheduleSessionOpacityCommit(for event: NSEvent) {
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
}
