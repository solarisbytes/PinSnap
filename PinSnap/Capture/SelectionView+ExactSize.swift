import AppKit

extension SelectionView {
    var isEditingExactSize: Bool { exactSizeEditorView != nil }

    /// 在选区上方/下方以内联输入条编辑精确宽高，避免 NSAlert 模态窗口层级与焦点问题。
    func beginExactSizeInput() {
        guard let current = selectionRect, hasValidSelection else {
            showHint("请先选择截图区域")
            return
        }
        if isEditingExactSize {
            if let widthField = exactSizeWidthField { window?.makeFirstResponder(widthField) }
            return
        }
        commitActiveTextIfNeeded()
        let scaleX = imagePixelSize.width / max(screenSize.width, 1)
        let scaleY = imagePixelSize.height / max(screenSize.height, 1)
        let initialWidth = sizeUnit == .px ? current.width * scaleX : current.width
        let initialHeight = sizeUnit == .px ? current.height * scaleY : current.height

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 236, height: 36))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.95).cgColor
        container.layer?.cornerRadius = 8

        let widthField = makeExactSizeField(value: initialWidth)
        let heightField = makeExactSizeField(value: initialHeight)
        widthField.frame = NSRect(x: 12, y: 6, width: 80, height: 24)
        heightField.frame = NSRect(x: 108, y: 6, width: 80, height: 24)
        let timesLabel = makeExactSizeLabel("×")
        timesLabel.frame = NSRect(x: 94, y: 6, width: 12, height: 24)
        let unitLabel = makeExactSizeLabel(sizeUnit.rawValue)
        unitLabel.frame = NSRect(x: 192, y: 6, width: 32, height: 24)
        for subview in [widthField, timesLabel, heightField, unitLabel] {
            container.addSubview(subview)
        }

        addSubview(container)
        exactSizeEditorView = container
        exactSizeWidthField = widthField
        exactSizeHeightField = heightField
        toolbarView.isHidden = true
        magnifierView.isHidden = true
        positionExactSizeEditor(container, near: current)
        window?.makeFirstResponder(widthField)
        widthField.selectText(nil)
        showHint("输入精确宽高（\(sizeUnit.rawValue)），Enter 应用，Esc 取消", duration: 2.5)
        needsDisplay = true
    }

    /// 应用当前输入的精确尺寸并关闭输入条；输入非法时保留输入条并返回 false。
    @discardableResult
    func commitExactSizeInput() -> Bool {
        guard isEditingExactSize, let current = selectionRect else { return false }
        let rawWidth = exactSizeWidthField?.currentEditor()?.string ?? exactSizeWidthField?.stringValue ?? ""
        let rawHeight = exactSizeHeightField?.currentEditor()?.string ?? exactSizeHeightField?.stringValue ?? ""
        guard let width = Double(rawWidth.trimmingCharacters(in: .whitespaces)),
              let height = Double(rawHeight.trimmingCharacters(in: .whitespaces)),
              width.isFinite, height.isFinite, width > 0, height > 0
        else {
            showHint("请输入有效的正数尺寸")
            return false
        }
        let scale = CGSize(
            width: imagePixelSize.width / max(screenSize.width, 1),
            height: imagePixelSize.height / max(screenSize.height, 1)
        )
        applyExactSize(width: width, height: height, current: current, scale: scale)
        removeExactSizeEditor()
        window?.makeFirstResponder(self)
        layoutToolbar()
        needsDisplay = true
        return true
    }

    func cancelExactSizeInput() {
        guard isEditingExactSize else { return }
        removeExactSizeEditor()
        window?.makeFirstResponder(self)
        layoutToolbar()
        needsDisplay = true
    }

    func removeExactSizeEditor() {
        exactSizeWidthField?.delegate = nil
        exactSizeHeightField?.delegate = nil
        exactSizeEditorView?.removeFromSuperview()
        exactSizeEditorView = nil
        exactSizeWidthField = nil
        exactSizeHeightField = nil
    }

    private func makeExactSizeField(value: CGFloat) -> NSTextField {
        let field = NSTextField(string: "\(Int(value.rounded()))")
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        field.alignment = .center
        field.delegate = self
        return field
    }

    private func makeExactSizeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.textColor = .white
        label.alignment = .center
        label.font = .systemFont(ofSize: 12, weight: .medium)
        return label
    }

    private func positionExactSizeEditor(_ editor: NSView, near selection: CGRect) {
        let size = editor.frame.size
        var originY = selection.maxY + 8
        if originY + size.height > bounds.maxY - 4 {
            originY = selection.minY - size.height - 8
        }
        originY = min(max(originY, bounds.minY + 4), max(bounds.minY + 4, bounds.maxY - size.height - 4))
        let originX = min(
            max(selection.midX - size.width / 2, bounds.minX + 4),
            max(bounds.minX + 4, bounds.maxX - size.width - 4)
        )
        editor.frame.origin = CGPoint(x: originX, y: originY)
    }

    private func applyExactSize(width: Double, height: Double, current: CGRect, scale: CGSize) {
        let targetPointSize = sizeUnit == .px
            ? CGSize(width: CGFloat(width) / scale.width, height: CGFloat(height) / scale.height)
            : CGSize(width: CGFloat(width), height: CGFloat(height))
        selectionRect = SelectionGeometry.resizedToSize(
            rect: current,
            targetSize: targetPointSize,
            in: bounds,
            minSize: minSelectionPointSize(),
            pixelScale: sizeUnit == .px ? scale : nil
        )
        layoutToolbar()
        needsDisplay = true
    }
}
