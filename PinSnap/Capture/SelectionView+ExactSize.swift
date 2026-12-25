import AppKit

extension SelectionView {
    var isEditingExactSize: Bool { exactSizeEditorView != nil }

    /// Edits exact width/height in an inline input bar above/below the selection to avoid NSAlert modal window-level
    /// and focus issues.
    func beginExactSizeInput() {
        guard let current = selectionRect, hasValidSelection else {
            showHint(L10n.tr("common.selectRegionFirst"))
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
        showHint(L10n.format("selection.hint.exactSize", sizeUnit.rawValue), duration: 2.5)
        needsDisplay = true
    }

    /// Applies the entered exact size and closes the input bar; keeps the bar and returns false for invalid input.
    @discardableResult
    func commitExactSizeInput() -> Bool {
        guard isEditingExactSize, let current = selectionRect else { return false }
        let rawWidth = exactSizeInputText(exactSizeWidthField)
        let rawHeight = exactSizeInputText(exactSizeHeightField)
        guard let width = Double(rawWidth),
              let height = Double(rawHeight),
              width.isFinite, height.isFinite, width > 0, height > 0
        else {
            showHint(L10n.tr("selection.error.invalidSize"))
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
        coordinateContext.pixelScale(for: selectionRect)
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
