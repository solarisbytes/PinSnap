import AppKit

extension SelectionView {
    func currentTextStyle(
        backgroundEnabled: Bool? = nil,
        strokeEnabled: Bool? = nil,
        baseColor: SRGBColor? = nil
    ) -> AnnotationTextStyle {
        annotationState.currentTextStyle(
            backgroundEnabled: backgroundEnabled,
            strokeEnabled: strokeEnabled,
            baseColor: baseColor
        )
    }

    func syncToolbarSelectionState() {
        guard let item = selectedAnnotation else {
            toolbarView.inspectedAnnotationTool = nil
            toolbarView.isShapeFilled = activeShapeFilled
            return
        }
        let tool = AnnotationEditing.tool(for: item)
        toolbarView.inspectedAnnotationTool = tool
        applyBasicStyleToToolbar(item, tool: tool)
        applySpecialStyleToToolbar(item, tool: tool)
        if dragMode == nil { layoutToolbar() }
    }

    private func applyBasicStyleToToolbar(_ item: AnnotationItem, tool: AnnotationTool) {
        if tool.usesColor { toolbarView.selectedColor = item.color }
        if tool.usesLineWidth { toolbarView.selectedLineWidth = item.lineWidth }
        if tool.usesLineStyle { toolbarView.selectedLineStyle = item.lineStyle }
        if tool.usesArrowStyle { toolbarView.selectedArrowStyle = item.arrowStyle }
        if tool.usesFillMode { toolbarView.isShapeFilled = item.isFilled }
        if tool.usesOpacity { toolbarView.selectedOpacity = item.opacity }
    }

    private func applySpecialStyleToToolbar(_ item: AnnotationItem, tool: AnnotationTool) {
        if tool.usesTextStyle {
            toolbarView.isTextBackgroundEnabled = item.textStyle.backgroundColor != nil
            toolbarView.isTextStrokeEnabled = item.textStyle.strokeWidth > 0
        }
        if case let .text(_, _, fontSize) = item.kind {
            toolbarView.selectedFontSize = fontSize
        }
        if case let .magnifier(_, _, magnification, shape, _, showConnector) = item.kind {
            toolbarView.selectedMagnifierFactor = magnification
            toolbarView.selectedMagnifierShape = shape
            toolbarView.isMagnifierConnectorEnabled = showConnector
        }
    }

    func syncToolbarHistoryState() {
        toolbarView.canUndo = history.canUndo
        toolbarView.canRedo = history.canRedo
    }

    func layoutToolbar() {
        guard let selection = selectionRect, hasValidSelection, dragMode == nil, !isInlineBarActive else {
            toolbarView.isHidden = true
            return
        }
        // Set a non-zero size before layout to avoid StackView constraint conflicts in a 0x0 container.
        let toolbarSize = toolbarView.fittingSize
        let anchorPoint = CGPoint(x: selection.midX, y: selection.minY)
        let host = overlayHost(forPrimaryLocalPoint: anchorPoint)
        if toolbarView.superview !== host.view {
            toolbarView.removeFromSuperview()
            host.view.addSubview(toolbarView)
        }
        toolbarHostOriginInPrimaryLocal = host.originInPrimaryLocal
        let selectionInHost = selection.offsetBy(dx: -host.originInPrimaryLocal.x, dy: -host.originInPrimaryLocal.y)
        toolbarView.frame = ToolbarView.preferredFrame(
            toolbarSize: toolbarSize,
            forSelection: selectionInHost,
            in: host.bounds
        )
        toolbarView.layoutSubtreeIfNeeded()
        toolbarView.isHidden = false
        notifySceneSync()
    }

    func setupToolbarBindings() {
        toolbarView.isHidden = true
        toolbarView.onSelectTool = { [weak self] tool in
            guard let self else { return }
            commitActiveTextIfNeeded()
            activeTool = tool
            if tool != .select {
                selectedAnnotationID = nil
            }
            toolbarView.selectedOpacity = tool == .highlighter ? activeHighlighterOpacity : activeOpacity
            layoutToolbar()
            needsDisplay = true
        }
        toolbarView.onSelectColor = { [weak self] color in self?.applyColorChange(color) }
        toolbarView.onSelectLineWidth = { [weak self] width in self?.applyLineWidthChange(width) }
        toolbarView.onSelectFontSize = { [weak self] fontSize in self?.applyFontSizeChange(fontSize) }
        toolbarView.onSelectLineStyle = { [weak self] style in self?.applyLineStyleChange(style) }
        toolbarView.onSelectArrowStyle = { [weak self] style in self?.applyArrowStyleChange(style) }
        toolbarView.onToggleShapeFilled = { [weak self] filled in self?.applyShapeFilledChange(filled) }
        toolbarView.onResetStyles = { [weak self] in self?.resetStylePreferences() }
        toolbarView.onToggleTextBackground = { [weak self] in self?.toggleTextBackground() }
        toolbarView.onToggleTextStroke = { [weak self] in self?.toggleTextStroke() }
        toolbarView.onSelectMagnifierShape = { [weak self] shape in self?.applyMagnifierShapeChange(shape) }
        toolbarView.onSelectMagnifierFactor = { [weak self] factor in self?.applyMagnifierFactorChange(factor) }
        toolbarView.onToggleMagnifierConnector = { [weak self] in self?.toggleMagnifierConnector() }
        toolbarView.onCycleAspectRatio = { [weak self] in self?.cycleAspectRatio() }
        toolbarView.onToggleSizeUnit = { [weak self] in self?.toggleSizeUnit() }
        toolbarView.onEditExactSize = { [weak self] in self?.beginExactSizeInput() }
        toolbarView.onUndo = { [weak self] in self?.performUndo() }
        toolbarView.onRedo = { [weak self] in self?.performRedo() }
        bindToolbarActions()
        addSubview(toolbarView)
        addSubview(magnifierView)
    }

    private func bindToolbarActions() {
        toolbarView.onOCR = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onOCR?()
        }
        toolbarView.onBarcode = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onBarcode?()
        }
        toolbarView.onToggleExportStyle = { [weak self] in
            guard let self else { return }
            activeExportStyle = toolbarView.isExportStyleEnabled ? .cardPreset : .none
            persistCurrentPreferences()
            showHint(
                toolbarView.isExportStyleEnabled ? L10n.tr("selection.exportStyle.on") : L10n
                    .tr("selection.exportStyle.off"),
                duration: 1.2
            )
        }
        toolbarView.onScrollCapture = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onScrollCapture?()
        }
        toolbarView.onSavePNG = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onSavePNG?()
        }
        toolbarView.onPin = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onPinSelection?()
        }
        toolbarView.onCancel = { [weak self] in self?.onCancel?() }
        toolbarView.onConfirmCopy = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onConfirmCopy?()
        }
    }

    private func applyColorChange(_ color: SRGBColor) {
        activeColor = color
        activeTextField?.textColor = color.nsColor
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, color: color) }
    }

    private func applyLineWidthChange(_ width: CGFloat) {
        activeLineWidth = width
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, lineWidth: width) }
    }

    private func applyFontSizeChange(_ fontSize: CGFloat) {
        activeFontSize = fontSize
        let viewScale = bounds.width > 0 && screenSize.width > 0 ? bounds.width / screenSize.width : 1
        activeTextField?.font = NSFont.systemFont(
            ofSize: AnnotationEditing.textFieldFontSize(fontSize, viewScale: viewScale),
            weight: .semibold
        )
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, fontSize: fontSize) }
    }

    private func applyLineStyleChange(_ style: AnnotationLineStyle) {
        activeLineStyle = style
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, lineStyle: style) }
    }

    private func applyArrowStyleChange(_ style: AnnotationArrowStyle) {
        activeArrowStyle = style
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, arrowStyle: style) }
    }

    private func applyShapeFilledChange(_ filled: Bool) {
        activeShapeFilled = filled
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, isFilled: filled) }
    }

    private func toggleTextBackground() {
        updateTextStyleToggle(isBackground: true, enabled: toolbarView.isTextBackgroundEnabled)
    }

    private func toggleTextStroke() {
        updateTextStyleToggle(isBackground: false, enabled: toolbarView.isTextStrokeEnabled)
    }

    private func updateTextStyleToggle(isBackground: Bool, enabled: Bool) {
        guard let item = selectedAnnotation, case .text = item.kind else {
            if isBackground {
                activeTextBackgroundEnabled = enabled
            } else {
                activeTextStrokeEnabled = enabled
            }
            persistCurrentPreferences()
            return
        }
        let bgOn = isBackground ? enabled : (item.textStyle.backgroundColor != nil)
        let strokeOn = isBackground ? (item.textStyle.strokeWidth > 0) : enabled
        let style = currentTextStyle(backgroundEnabled: bgOn, strokeEnabled: strokeOn, baseColor: item.color)
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, textStyle: style) }
    }

    private func applyMagnifierShapeChange(_ shape: MagnifierShape) {
        activeMagnifierShape = shape
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedMagnifier($0, shape: shape, in: interactionBounds) }
    }

    private func applyMagnifierFactorChange(_ factor: CGFloat) {
        activeMagnifierFactor = factor
        persistCurrentPreferences()
        applyStyleToSelectedAnnotation {
            AnnotationEditing.updatedMagnifier($0, magnification: factor, in: interactionBounds)
        }
    }

    private func toggleMagnifierConnector() {
        activeMagnifierConnectorEnabled = toolbarView.isMagnifierConnectorEnabled
        persistCurrentPreferences()
        let show = activeMagnifierConnectorEnabled
        applyStyleToSelectedAnnotation {
            AnnotationEditing.updatedMagnifier($0, showConnector: show, in: interactionBounds)
        }
    }

    func cycleAspectRatio() {
        let all = SelectionAspectRatio.allCases
        let currentIndex = all.firstIndex(of: aspectRatio) ?? 0
        aspectRatio = all[(currentIndex + 1) % all.count]
        toolbarView.selectedAspectRatio = aspectRatio
        showHint(L10n.format("selection.hint.aspectRatio", aspectRatio.displayTitle), duration: 1.0)
    }

    func toggleSizeUnit() {
        sizeUnit = sizeUnit.toggled
        toolbarView.selectedSizeUnit = sizeUnit
        persistCurrentPreferences()
        needsDisplay = true
        showHint(L10n.format("selection.hint.sizeUnit", sizeUnit.rawValue), duration: 1.0)
    }

    private func applyStyleToSelectedAnnotation(_ transform: (AnnotationItem) -> AnnotationItem) {
        guard let item = selectedAnnotation else { return }
        if history.replace(id: item.id, with: transform(item)) {
            syncToolbarHistoryState()
            needsDisplay = true
        }
    }

    func beginTextInput(at point: CGPoint, editing item: AnnotationItem? = nil) {
        removeActiveTextField()
        let config = resolveTextInputConfig(at: point, editing: item)
        let host = overlayHost(forPrimaryLocalPoint: config.origin)
        let hostOrigin = CGPoint(
            x: config.origin.x - host.originInPrimaryLocal.x,
            y: config.origin.y - host.originInPrimaryLocal.y
        )
        let viewScale = bounds.width > 0 && screenSize.width > 0 ? bounds.width / screenSize.width : 1
        let displayFontSize = AnnotationEditing.textFieldFontSize(config.fontSize, viewScale: viewScale)
        let fieldWidth = min(max(host.bounds.maxX - hostOrigin.x - 16, 120), 320)
        let fieldHeight = max(displayFontSize + 12, 28)
        let rect = CGRect(x: hostOrigin.x, y: hostOrigin.y - 4, width: fieldWidth, height: fieldHeight)
        let field = NSTextField(frame: rect)
        field.font = NSFont.systemFont(ofSize: displayFontSize, weight: .semibold)
        field.textColor = config.color.nsColor
        field.backgroundColor = NSColor(white: 0.1, alpha: 0.65)
        field.isBordered = true
        field.focusRingType = .none
        field.stringValue = config.initialText
        field.placeholderString = L10n.tr("selection.text.placeholder")
        field.delegate = self
        host.view.addSubview(field)
        activeTextField = field
        activeTextOrigin = config.origin
        magnifierView.isHidden = true
        _ = onMultiScreenMagnifierSync?(point)
        host.view.window?.makeKeyAndOrderFront(nil)
        host.view.window?.makeFirstResponder(field)
        notifySceneSync()
    }

    private struct TextInputConfig {
        let fontSize: CGFloat
        let color: SRGBColor
        let origin: CGPoint
        let initialText: String
    }

    private func resolveTextInputConfig(at point: CGPoint, editing item: AnnotationItem?) -> TextInputConfig {
        if let item, case let .text(existingOrigin, content, existingFontSize) = item.kind {
            editingAnnotationID = item.id
            savedTextEditColor = activeColor
            savedTextEditFontSize = activeFontSize
            activeFontSize = existingFontSize
            activeColor = item.color
            return TextInputConfig(
                fontSize: existingFontSize,
                color: item.color,
                origin: existingOrigin,
                initialText: content
            )
        }
        editingAnnotationID = nil
        savedTextEditColor = nil
        savedTextEditFontSize = nil
        return TextInputConfig(
            fontSize: activeFontSize,
            color: activeColor,
            origin: CGPoint(x: point.x, y: point.y - activeFontSize / 2),
            initialText: ""
        )
    }

    func commitActiveTextIfNeeded() {
        guard let field = activeTextField, let origin = activeTextOrigin else { return }
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
            editor.unmarkText()
        }
        let rawText = field.currentEditor()?.string ?? field.stringValue
        field.validateEditing()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let editingID = editingAnnotationID
        let savedColor = savedTextEditColor
        let savedSize = savedTextEditFontSize
        removeActiveTextField()
        if let editingID, let existing = history.annotations.first(where: { $0.id == editingID }) {
            if let savedColor { activeColor = savedColor }
            if let savedSize { activeFontSize = savedSize }
            if trimmed.isEmpty {
                history.remove(id: editingID)
                selectedAnnotationID = nil
            } else {
                history.replace(id: editingID, with: AnnotationEditing.updatedText(existing, content: trimmed))
            }
            syncToolbarHistoryState()
        } else if !trimmed.isEmpty {
            history.append(AnnotationItem(
                kind: .text(origin: origin, content: trimmed, fontSize: activeFontSize),
                color: activeColor,
                lineWidth: activeLineWidth,
                opacity: activeOpacity,
                textStyle: currentTextStyle()
            ))
            syncToolbarHistoryState()
        }
        notifySceneSync()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() {
            return false
        }
        if control === exactSizeWidthField || control === exactSizeHeightField {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                commitExactSizeInput()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                cancelExactSizeInput()
                return true
            }
            return false
        }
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
}
