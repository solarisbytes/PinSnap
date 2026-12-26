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
    func groupButtonClicked(_ sender: ToolbarIconButton) {
        let allGroups = ToolbarToolGroup.allCases
        guard sender.tag >= 0, sender.tag < allGroups.count else { return }
        let group = allGroups[sender.tag]
        if group.alwaysOpensMenuOnClick || group.contains(selectedTool) {
            showGroupMenu(for: group, relativeTo: sender)
            return
        }
        let targetTool = lastToolByGroup[group] ?? group.defaultTool
        selectedTool = targetTool
        onSelectTool?(targetTool)
    }

    func showGroupMenu(for group: ToolbarToolGroup, relativeTo anchor: ToolbarIconButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for tool in group.tools {
            let item = NSMenuItem(
                title: ToolbarIconLibrary.menuTitle(for: tool),
                action: #selector(groupMenuItemClicked(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = AnnotationTool.allCases.firstIndex(of: tool) ?? 0
            item.image = ToolbarIconLibrary.icon(for: tool)
            item.state = (tool == selectedTool) ? .on : .off
            menu.addItem(item)
        }
        presentMenu(menu, relativeTo: anchor)
    }

    @objc
    private func groupMenuItemClicked(_ sender: NSMenuItem) {
        let all = AnnotationTool.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        let tool = all[sender.tag]
        if let group = ToolbarToolGroup.group(containing: tool) {
            lastToolByGroup[group] = tool
        }
        selectedTool = tool
        onSelectTool?(tool)
    }

    @objc
    func moreButtonClicked(_ sender: ToolbarIconButton) {
        presentMenu(makeMoreMenu(), relativeTo: sender)
    }

    private func presentMenu(_ menu: NSMenu, relativeTo anchor: ToolbarIconButton) {
        tooltipController.hide()
        anchor.resetHoverState()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY + 4), in: anchor)
    }

    private func makeMenuItem(
        title: String,
        symbol: String,
        action: Selector?,
        isChecked: Bool = false
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        item.image = ToolbarIconLibrary.symbolImage(symbol)
        item.state = isChecked ? .on : .off
        return item
    }

    private func makeMoreMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(makeMenuItem(
            title: L10n.tr("toolbar.menu.barcode"),
            symbol: "qrcode.viewfinder",
            action: #selector(barcodeClicked)
        ))
        menu.addItem(makeMenuItem(
            title: L10n.tr("toolbar.menu.exportStyle"),
            symbol: "sparkles.rectangle.stack",
            action: #selector(exportStyleClicked),
            isChecked: isExportStyleEnabled
        ))
        menu.addItem(.separator())

        let ratioHeader = makeMenuItem(
            title: L10n.tr("toolbar.menu.aspectRatio"),
            symbol: "aspectratio",
            action: nil
        )
        ratioHeader.submenu = makeAspectRatioSubmenu()
        menu.addItem(ratioHeader)

        menu.addItem(makeMenuItem(
            title: "\(L10n.tr("toolbar.menu.sizeUnit")): \(selectedSizeUnit.rawValue) (U)",
            symbol: "arrow.left.and.right",
            action: #selector(sizeUnitClicked)
        ))
        menu.addItem(makeMenuItem(
            title: L10n.tr("toolbar.menu.exactSize"),
            symbol: "ruler",
            action: #selector(exactSizeClicked)
        ))
        return menu
    }

    private func makeAspectRatioSubmenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (index, ratio) in SelectionAspectRatio.allCases.enumerated() {
            let item = NSMenuItem(
                title: ratio.displayTitle,
                action: #selector(aspectRatioItemClicked(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            item.state = (ratio == selectedAspectRatio) ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    @objc
    func aspectRatioItemClicked(_ sender: NSMenuItem) {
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
