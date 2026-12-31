import AppKit

extension ToolbarView {
    @objc
    func toolButtonClicked(_ sender: NSButton) {
        let all = AnnotationTool.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        let tool = all[sender.tag]
        let wasActive = selectedTool == tool
        selectedTool = tool
        if let presentation = subToolbarPresentation(for: tool) {
            presentSubToolbar(presentation, toggle: wasActive)
        } else {
            dismissSubToolbar()
        }
        onSelectTool?(tool)
    }

    private func subToolbarPresentation(for tool: AnnotationTool) -> ToolbarSubToolbarPresentation? {
        if tool == .select, let inspected = inspectedAnnotationTool, inspected.usesStyleOptions {
            return .tool(inspected)
        }
        return tool.usesStyleOptions ? .tool(tool) : nil
    }

    @objc
    func groupButtonClicked(_ sender: ToolbarIconButton) {
        let allGroups = ToolbarToolGroup.allCases
        guard sender.tag >= 0, sender.tag < allGroups.count else { return }
        let group = allGroups[sender.tag]
        if presentedSubToolbar == .group(group) {
            dismissSubToolbarForExplicitClose()
            return
        }
        if !group.opensSubToolbarWithoutChangingTool, !group.contains(selectedTool) {
            let targetTool = lastToolByGroup[group] ?? group.defaultTool
            selectedTool = targetTool
            onSelectTool?(targetTool)
        }
        presentSubToolbar(.group(group), toggle: false)
    }

    @objc
    func subToolbarVariantClicked(_ sender: NSButton) {
        let all = AnnotationTool.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        let tool = all[sender.tag]
        if let group = ToolbarToolGroup.group(containing: tool) {
            lastToolByGroup[group] = tool
        }
        selectedTool = tool
        onSelectTool?(tool)
        if case .group = presentedSubToolbar {
            updateControlStates()
        } else {
            presentSubToolbar(.tool(tool), toggle: false)
        }
    }

    @objc
    func moreButtonClicked(_: ToolbarIconButton) {
        presentSubToolbar(.more, toggle: true)
    }

    func presentSubToolbar(_ presentation: ToolbarSubToolbarPresentation, toggle: Bool) {
        if case let .tool(tool) = presentation, !tool.usesStyleOptions {
            dismissSubToolbar()
            return
        }
        if toggle, presentedSubToolbar == presentation {
            dismissSubToolbarForExplicitClose()
            return
        }
        tooltipController.hide()
        suppressesInspectedAutoPresentation = false
        presentedSubToolbar = presentation
        updateControlStates()
    }

    func presentInspectedAnnotationSubToolbarIfNeeded() {
        guard !suppressesInspectedAutoPresentation,
              let tool = inspectedAnnotationTool,
              tool.usesStyleOptions
        else { return }
        if selectedTool == .select {
            if case let .tool(shown) = presentedSubToolbar, shown == tool { return }
            presentSubToolbar(.tool(tool), toggle: false)
            return
        }
        switch presentedSubToolbar {
        case let .tool(shown) where shown == tool:
            return
        case let .group(group) where group.contains(tool):
            updateControlStates()
        default:
            presentSubToolbar(.tool(tool), toggle: false)
        }
    }

    func syncSubToolbarForActiveTool(_ tool: AnnotationTool) {
        guard let presentation = subToolbarPresentation(for: tool) else {
            dismissSubToolbar()
            return
        }
        switch presentedSubToolbar {
        case let .group(group) where group.contains(tool):
            updateControlStates()
        case let .tool(shown) where shown == tool:
            updateControlStates()
        case .more:
            updateControlStates()
        case .some:
            presentSubToolbar(presentation, toggle: false)
        case nil:
            guard !suppressesInspectedAutoPresentation else { return }
            presentSubToolbar(presentation, toggle: false)
        }
    }

    private var isSubToolbarPresented: Bool {
        presentedSubToolbar != nil || subToolbarPanel?.isVisible == true
    }

    @discardableResult
    func dismissSubToolbarIfNeeded() -> Bool {
        guard isSubToolbarPresented else { return false }
        dismissSubToolbarForExplicitClose()
        return true
    }

    func dismissSubToolbarForExplicitClose() {
        suppressesInspectedAutoPresentation = true
        dismissSubToolbar()
    }

    func dismissSubToolbar() {
        guard isSubToolbarPresented else { return }
        presentedSubToolbar = nil
        subToolbarPanel?.orderOut(nil)
        variantContainer.isHidden = true
        optionsContainer.isHidden = true
        moreContainer.isHidden = true
        for button in variantButtons.values {
            button.resetHoverState()
        }
        subToolbarContentView.invalidateIntrinsicContentSize()
    }

    func repositionSubToolbarIfNeeded() {
        guard presentedSubToolbar != nil else { return }
        guard !isHiddenOrHasHiddenAncestor, let hostWindow = window, hostWindow.isVisible else {
            subToolbarPanel?.orderOut(nil)
            return
        }
        let panel = ensureSubToolbarPanel()
        let content = subToolbarContentView
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let anchorInWindow = mainBarContainer.convert(mainBarContainer.bounds, to: nil)
        let anchorOnScreen = hostWindow.convertToScreen(anchorInWindow)
        let visibleFrame = hostWindow.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = ToolbarSubToolbarPlacement.preferredFrame(
            size: size,
            anchor: anchorOnScreen,
            in: visibleFrame
        )
        let nextLevel = NSWindow.Level(rawValue: hostWindow.level.rawValue + 1)
        if panel.isVisible, panel.contentView === content, panel.frame == frame, panel.level == nextLevel {
            return
        }
        if panel.contentView !== content {
            panel.contentView = content
        }
        panel.level = nextLevel
        panel.setFrame(frame, display: true)
        content.frame = NSRect(origin: .zero, size: frame.size)
        content.layoutSubtreeIfNeeded()
        panel.invalidateCursorRects(for: content)
        panel.orderFrontRegardless()
    }

    private func ensureSubToolbarPanel() -> ToolbarSubToolbarPanel {
        if let subToolbarPanel { return subToolbarPanel }
        let panel = ToolbarSubToolbarPanel()
        subToolbarPanel = panel
        return panel
    }

    @objc
    func aspectRatioButtonClicked(_ sender: NSButton) {
        let all = SelectionAspectRatio.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        let ratio = all[sender.tag]
        selectedAspectRatio = ratio
        onSelectAspectRatio?(ratio)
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
        SharedColorPanelCoordinator.shared.present(
            owner: self,
            target: self,
            action: #selector(customColorPanelChanged(_:)),
            color: selectedColor.nsColor
        )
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
        let styles = AnnotationArrowStyle.allCases
        guard sender.selectedSegment >= 0, sender.selectedSegment < styles.count else { return }
        selectedArrowStyle = styles[sender.selectedSegment]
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
    func sizeUnitClicked() { onToggleSizeUnit?() }
    @objc
    func exactSizeClicked() {
        dismissSubToolbar()
        onEditExactSize?()
    }

    @objc
    func undoClicked() { onUndo?() }
    @objc
    func redoClicked() { onRedo?() }
    @objc
    func ocrClicked() {
        dismissSubToolbar()
        onOCR?()
    }

    @objc
    func barcodeClicked() {
        dismissSubToolbar()
        onBarcode?()
    }

    @objc
    func exportStyleClicked() {
        isExportStyleEnabled.toggle()
        onToggleExportStyle?()
    }

    @objc
    func scrollCaptureClicked() {
        dismissSubToolbar()
        onScrollCapture?()
    }

    @objc
    func saveClicked() {
        dismissSubToolbar()
        onSavePNG?()
    }

    @objc
    func pinClicked() {
        dismissSubToolbar()
        onPin?()
    }

    @objc
    func cancelClicked() {
        dismissSubToolbar()
        onCancel?()
    }

    @objc
    func doneClicked() {
        dismissSubToolbar()
        onConfirmCopy?()
    }
}
