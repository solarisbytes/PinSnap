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
            if let widthField = exactSizeWidthField { widthField.window?.makeFirstResponder(widthField) }
            return
        }
        commitActiveTextIfNeeded()
        let pixelSize = pixelCropSize
        let initialWidth = sizeUnit == .px ? pixelSize.width : current.width
        let initialHeight = sizeUnit == .px ? pixelSize.height : current.height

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
        placeInlineBarNearSelection(container, near: current)
        container.window?.makeKeyAndOrderFront(nil)
        container.window?.makeFirstResponder(widthField)
        widthField.selectText(nil)
        showHint("输入精确宽高（\(sizeUnit.rawValue)），Enter 应用，Esc 取消", duration: 2.5)
        needsDisplay = true
    }

    /// 应用当前输入的精确尺寸并关闭输入条；输入非法时保留输入条并返回 false。
    @discardableResult
    func commitExactSizeInput() -> Bool {
        guard isEditingExactSize, let current = selectionRect else { return false }
        let rawWidth = exactSizeInputText(exactSizeWidthField)
        let rawHeight = exactSizeInputText(exactSizeHeightField)
        guard let width = Double(rawWidth),
              let height = Double(rawHeight),
              width.isFinite, height.isFinite, width > 0, height > 0
        else {
            showHint("请输入有效的正数尺寸")
            return false
        }
        applyExactSize(width: width, height: height, current: current, scale: exactSizePixelScale)
        dismissExactSizeEditor()
        return true
    }

    func cancelExactSizeInput() {
        guard isEditingExactSize else { return }
        dismissExactSizeEditor()
    }

    private var exactSizePixelScale: CGSize {
        let useSelectionScale = multiScreenLayout != nil && replayState == nil
        if useSelectionScale, let current = selectionRect, current.width > 0, current.height > 0 {
            let pixels = pixelCropSize
            return CGSize(width: pixels.width / current.width, height: pixels.height / current.height)
        }
        let activeScreen = replayState?.baseRect.size ?? screenSize
        let activePixels = replayState.map {
            CGSize(width: $0.entry.croppedBaseImage.width, height: $0.entry.croppedBaseImage.height)
        } ?? imagePixelSize
        return CGSize(
            width: activePixels.width / max(activeScreen.width, 1),
            height: activePixels.height / max(activeScreen.height, 1)
        )
    }

    private func exactSizeInputText(_ field: NSTextField?) -> String {
        let raw = field?.currentEditor()?.string ?? field?.stringValue ?? ""
        return raw.trimmingCharacters(in: .whitespaces)
    }

    private func dismissExactSizeEditor() {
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

    private func applyExactSize(width: Double, height: Double, current: CGRect, scale: CGSize) {
        let targetPointSize = sizeUnit == .px
            ? CGSize(width: CGFloat(width) / scale.width, height: CGFloat(height) / scale.height)
            : CGSize(width: CGFloat(width), height: CGFloat(height))
        selectionRect = SelectionGeometry.resizedToSize(
            rect: current,
            targetSize: targetPointSize,
            in: interactionBounds,
            minSize: minSelectionPointSize(),
            pixelScale: sizeUnit == .px ? scale : nil
        )
    }
}
