import AppKit

extension SelectionView {
    func setupToolbarBindings() {
        toolbarView.isHidden = true
        toolbarView.onSelectTool = { [weak self] tool in
            guard let self else { return }
            commitActiveTextIfNeeded()
            activeTool = tool
            if tool != .select {
                selectedAnnotationID = nil
            }
            layoutToolbar()
            needsDisplay = true
        }
        toolbarView.onSelectColor = { [weak self] color in self?.applyColorChange(color) }
        toolbarView.onSelectLineWidth = { [weak self] width in self?.applyLineWidthChange(width) }
        toolbarView.onSelectFontSize = { [weak self] fontSize in self?.applyFontSizeChange(fontSize) }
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
            showHint(toolbarView.isExportStyleEnabled ? "已开启圆角与阴影导出" : "已关闭圆角与阴影导出", duration: 1.2)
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
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, color: color) }
    }

    private func applyLineWidthChange(_ width: CGFloat) {
        activeLineWidth = width
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, lineWidth: width) }
    }

    private func applyFontSizeChange(_ fontSize: CGFloat) {
        activeFontSize = fontSize
        activeTextField?.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        applyStyleToSelectedAnnotation { AnnotationEditing.updatedStyle($0, fontSize: fontSize) }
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
        let fieldWidth = min(max(bounds.maxX - config.origin.x - 16, 120), 320)
        let fieldHeight = max(config.fontSize + 12, 28)
        let rect = CGRect(x: config.origin.x, y: config.origin.y - 4, width: fieldWidth, height: fieldHeight)
        let field = NSTextField(frame: rect)
        field.font = NSFont.systemFont(ofSize: config.fontSize, weight: .semibold)
        field.textColor = config.color.nsColor
        field.backgroundColor = NSColor(white: 0.1, alpha: 0.65)
        field.isBordered = true
        field.focusRingType = .none
        field.stringValue = config.initialText
        field.placeholderString = "输入文字，Enter 提交"
        field.delegate = self
        addSubview(field)
        activeTextField = field
        activeTextOrigin = config.origin
        magnifierView.isHidden = true
        window?.makeFirstResponder(field)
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
        window?.makeFirstResponder(self)
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let editingID = editingAnnotationID
        removeActiveTextField()
        if let editingID, let existing = history.annotations.first(where: { $0.id == editingID }) {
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
                lineWidth: activeLineWidth
            ))
            syncToolbarHistoryState()
        }
        needsDisplay = true
    }
}
