import AppKit

extension ToolbarView {
    @objc
    func toolButtonClicked(_ sender: NSButton) {
        let all = AnnotationTool.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        selectedTool = all[sender.tag]
        onSelectTool?(selectedTool)
    }

    @objc
    func colorButtonClicked(_ sender: NSButton) {
        let allColors = basePalette + customPalette
        guard sender.tag >= 0, sender.tag < allColors.count else { return }
        selectedColor = allColors[sender.tag]
        onSelectColor?(selectedColor)
    }

    @objc
    func customColorClicked() {
        let panel = NSColorPanel.shared
        if Self.savedColorPanelLevel == nil {
            Self.savedColorPanelLevel = panel.level
            Self.savedColorPanelCollectionBehavior = panel.collectionBehavior
        }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
        panel.showsAlpha = false
        panel.setTarget(self)
        panel.setAction(#selector(customColorPanelChanged(_:)))
        Self.activeColorPanelOwner = self
        panel.color = selectedColor.nsColor
        panel.orderFront(nil)
    }

    @objc
    func customColorPanelChanged(_ sender: NSColorPanel) {
        guard let converted = sender.color.usingColorSpace(.sRGB) else { return }
        let color = SRGBColor(
            red: converted.redComponent,
            green: converted.greenComponent,
            blue: converted.blueComponent
        )
        if !basePalette.contains(color) {
            customPalette.removeAll { $0 == color }
            customPalette.insert(color, at: 0)
            if customPalette.count > maxCustomColors {
                customPalette.removeLast(customPalette.count - maxCustomColors)
            }
            saveCustomPalette()
            rebuildColorSwatches()
        }
        selectedColor = color
        onSelectColor?(color)
    }

    @objc
    func widthChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < lineWidths.count else { return }
        selectedLineWidth = lineWidths[idx]
        onSelectLineWidth?(lineWidths[idx])
    }

    @objc
    func lineStyleChanged(_ sender: NSSegmentedControl) {
        let all = AnnotationLineStyle.allCases
        guard sender.selectedSegment >= 0, sender.selectedSegment < all.count else { return }
        selectedLineStyle = all[sender.selectedSegment]
        onSelectLineStyle?(selectedLineStyle)
    }

    @objc
    func arrowStyleChanged(_ sender: NSSegmentedControl) {
        selectedArrowStyle = sender.selectedSegment == 1 ? .double : .single
        onSelectArrowStyle?(selectedArrowStyle)
    }

    @objc
    func fillModeChanged(_ sender: NSSegmentedControl) {
        isShapeFilled = sender.selectedSegment == 1
        onToggleShapeFilled?(isShapeFilled)
    }

    @objc
    func resetStylesClicked() {
        onResetStyles?()
    }

    @objc
    func fontChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < fontSizes.count else { return }
        selectedFontSize = fontSizes[idx]
        onSelectFontSize?(fontSizes[idx])
    }

    @objc
    func textBackgroundClicked() {
        isTextBackgroundEnabled.toggle()
        onToggleTextBackground?()
    }

    @objc
    func textStrokeClicked() {
        isTextStrokeEnabled.toggle()
        onToggleTextStroke?()
    }

    @objc
    func magnifierShapeChanged(_ sender: NSSegmentedControl) {
        selectedMagnifierShape = sender.selectedSegment == 1 ? .square : .circle
        onSelectMagnifierShape?(selectedMagnifierShape)
    }

    @objc
    func magnifierFactorChanged(_ sender: NSSegmentedControl) {
        guard sender.selectedSegment >= 0, sender.selectedSegment < magnifierFactors.count else { return }
        selectedMagnifierFactor = magnifierFactors[sender.selectedSegment]
        onSelectMagnifierFactor?(selectedMagnifierFactor)
    }

    @objc
    func magnifierConnectorClicked() {
        isMagnifierConnectorEnabled.toggle()
        onToggleMagnifierConnector?()
    }

    @objc
    func aspectRatioClicked() { onCycleAspectRatio?() }
    @objc
    func sizeUnitClicked() { onToggleSizeUnit?() }
    @objc
    func exactSizeClicked() { onEditExactSize?() }
    @objc
    func undoClicked() { onUndo?() }
    @objc
    func redoClicked() { onRedo?() }
    @objc
    func ocrClicked() { onOCR?() }
    @objc
    func barcodeClicked() { onBarcode?() }
    @objc
    func exportStyleClicked() {
        isExportStyleEnabled.toggle()
        onToggleExportStyle?()
    }

    @objc
    func scrollCaptureClicked() { onScrollCapture?() }
    @objc
    func saveClicked() { onSavePNG?() }
    @objc
    func pinClicked() { onPin?() }
    @objc
    func cancelClicked() { onCancel?() }
    @objc
    func doneClicked() { onConfirmCopy?() }
}
