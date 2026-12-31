import AppKit

extension ToolbarView {
    func setupSubToolbarContent() {
        variantContainer.translatesAutoresizingMaskIntoConstraints = false
        variantContainer.wantsLayer = true
        variantContainer.layer?.backgroundColor = HUDStyle.subtleFill.cgColor
        variantContainer.layer?.cornerRadius = HUDStyle.Radius.medium
        variantContainer.layer?.masksToBounds = true
        variantStack.orientation = .horizontal
        variantStack.alignment = .centerY
        variantStack.spacing = 2
        variantStack.detachesHiddenViews = true
        pinStack(variantStack, to: variantContainer, insets: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))

        optionsContainer.translatesAutoresizingMaskIntoConstraints = false
        moreContainer.translatesAutoresizingMaskIntoConstraints = false
        subToolbarContentView.rowsStack.addArrangedSubview(variantContainer)
        subToolbarContentView.rowsStack.addArrangedSubview(optionsContainer)
        subToolbarContentView.rowsStack.addArrangedSubview(moreContainer)
        setupMoreControls()
        variantContainer.isHidden = true
        optionsContainer.isHidden = true
        moreContainer.isHidden = true
    }

    private func setupMoreControls() {
        moreStack.orientation = .horizontal
        moreStack.alignment = .centerY
        moreStack.spacing = 4
        moreStack.detachesHiddenViews = true
        pinStack(moreStack, to: moreContainer, insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))

        for (index, ratio) in SelectionAspectRatio.allCases.enumerated() {
            let button = ToolbarTextButton()
            configureTextActionButton(button, title: ratio.displayTitle, tooltip: ratio.displayTitle)
            button.tag = index
            button.target = self
            button.action = #selector(aspectRatioButtonClicked(_:))
            moreStack.addArrangedSubview(button)
            aspectRatioButtons.append(button)
        }
        moreStack.addArrangedSubview(makeSeparator())

        addMoreButton(
            exportStyleButton,
            title: L10n.tr("toolbar.menu.exportStyle"),
            action: #selector(exportStyleClicked)
        )
        addMoreButton(sizeUnitButton, title: L10n.tr("toolbar.menu.sizeUnit"), action: #selector(sizeUnitClicked))
        addMoreButton(exactSizeButton, title: L10n.tr("toolbar.menu.exactSize"), action: #selector(exactSizeClicked))
        addMoreButton(barcodeButton, title: L10n.tr("toolbar.menu.barcode"), action: #selector(barcodeClicked))
    }

    private func addMoreButton(_ button: NSButton, title: String, action: Selector) {
        configureTextActionButton(button, title: title, tooltip: title)
        button.target = self
        button.action = action
        moreStack.addArrangedSubview(button)
    }

    func updateControlStates() {
        for (tool, button) in directToolButtons {
            button.isActiveHighlight = (tool == selectedTool)
        }
        for (group, button) in groupToolButtons {
            let containsSelected = group.contains(selectedTool)
            let displayTool = containsSelected ? selectedTool : (lastToolByGroup[group] ?? group.defaultTool)
            button.isActiveHighlight = containsSelected
            let nextState = (tool: displayTool, containsSelected: containsSelected)
            if let prev = displayedGroupState[group], prev == nextState { continue }
            displayedGroupState[group] = nextState
            let tooltip = ToolbarIconLibrary.groupTooltip(for: group, activeTool: displayTool)
            button.image = ToolbarIconLibrary.icon(for: displayTool, accessibilityDescription: tooltip)
            button.tooltipText = tooltip
        }
        moreButton.showsStatusDot = (selectedAspectRatio != .free || isExportStyleEnabled)

        let styleTool = currentStyleTool()
        updateOptionVisibility(for: styleTool)
        updateSubToolbarContent()
        syncOptionValues()
        invalidateIntrinsicContentSize()
        repositionSubToolbarIfNeeded()
    }

    private func currentStyleTool() -> AnnotationTool {
        if let inspected = inspectedAnnotationTool, inspected.usesStyleOptions {
            switch presentedSubToolbar {
            case nil, .tool:
                return inspected
            case let .group(group) where group.contains(inspected):
                return inspected
            default:
                break
            }
        }
        if let presentedSubToolbar {
            switch presentedSubToolbar {
            case let .group(group):
                return group.contains(selectedTool)
                    ? selectedTool
                    : (lastToolByGroup[group] ?? group.defaultTool)
            case let .tool(tool):
                return tool
            case .more:
                return selectedTool
            }
        }
        return (selectedTool == .select ? inspectedAnnotationTool : selectedTool) ?? selectedTool
    }

    private func updateOptionVisibility(for styleTool: AnnotationTool) {
        let showOptions = styleTool.usesStyleOptions
        optionsContainer.isHidden = !showOptions
        paletteStack.isHidden = !styleTool.usesColor
        customColorButton.isHidden = !styleTool.usesColor
        paletteSeparator.isHidden = !styleTool.usesColor
        widthSegment.isHidden = !styleTool.usesLineWidth
        let taperedArrowHidesLineStyle = styleTool == .arrow && selectedArrowStyle == .tapered
        lineStyleSegment.isHidden = !styleTool.usesLineStyle
            || (styleTool.usesFillMode && isShapeFilled)
            || taperedArrowHidesLineStyle
        arrowStyleSegment.isHidden = !styleTool.usesArrowStyle
        fillModeSegment.isHidden = !styleTool.usesFillMode
        fontSegment.isHidden = !styleTool.usesFontSize
        textBackgroundButton.isHidden = !styleTool.usesTextStyle
        textStrokeButton.isHidden = !styleTool.usesTextStyle
        magnifierShapeSegment.isHidden = !styleTool.usesMagnifierStyle
        magnifierFactorSegment.isHidden = !styleTool.usesMagnifierStyle
        magnifierConnectorButton.isHidden = !styleTool.usesMagnifierStyle
        opacityControl.isHidden = !styleTool.usesOpacity
        resetSeparator.isHidden = !showOptions
        resetStyleButton.isHidden = !showOptions
    }

    private func updateSubToolbarContent() {
        switch presentedSubToolbar {
        case nil:
            variantContainer.isHidden = true
            optionsContainer.isHidden = true
            moreContainer.isHidden = true
        case let .group(group):
            rebuildVariantButtonsIfNeeded(for: group)
            variantContainer.isHidden = false
            moreContainer.isHidden = true
        case .tool:
            variantContainer.isHidden = true
            moreContainer.isHidden = true
        case .more:
            variantContainer.isHidden = true
            optionsContainer.isHidden = true
            moreContainer.isHidden = false
        }
        updateVariantHighlights()
        subToolbarContentView.invalidateIntrinsicContentSize()
    }

    private func rebuildVariantButtonsIfNeeded(for group: ToolbarToolGroup) {
        guard displayedVariantGroup != group || variantButtons.isEmpty else { return }
        displayedVariantGroup = group
        for view in variantStack.arrangedSubviews {
            variantStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        variantButtons.removeAll()
        for tool in group.tools {
            let button = ToolbarIconButton()
            button.image = ToolbarIconLibrary.icon(
                for: tool,
                accessibilityDescription: ToolbarIconLibrary.tooltip(for: tool)
            )
            button.preferredButtonSize = CGSize(width: 32, height: 28)
            button.tooltipText = ToolbarIconLibrary.tooltip(for: tool)
            button.normalTintColor = .white
            button.tag = AnnotationTool.allCases.firstIndex(of: tool) ?? 0
            button.target = self
            button.action = #selector(subToolbarVariantClicked(_:))
            let slot = ToolbarButtonSlotView(button: button, size: button.preferredButtonSize)
            variantStack.addArrangedSubview(slot)
            variantButtons[tool] = button
        }
    }

    private func updateVariantHighlights() {
        for (tool, button) in variantButtons {
            button.isActiveHighlight = (tool == selectedTool)
        }
    }

    private func syncOptionValues() {
        for (color, button) in colorButtons {
            (button as? ToolbarColorSwatchButton)?.setSelected(color == selectedColor)
        }
        if let index = lineWidths.firstIndex(where: { abs($0 - selectedLineWidth) < 0.5 }) {
            widthSegment.selectedSegment = index
        }
        if let index = AnnotationLineStyle.allCases.firstIndex(of: selectedLineStyle) {
            lineStyleSegment.selectedSegment = index
        }
        arrowStyleSegment.selectedSegment = AnnotationArrowStyle.allCases.firstIndex(of: selectedArrowStyle) ?? 0
        fillModeSegment.selectedSegment = isShapeFilled ? 1 : 0
        if let index = fontSizes.firstIndex(where: { abs($0 - selectedFontSize) < 0.5 }) {
            fontSegment.selectedSegment = index
        }
        setToggleHighlight(textBackgroundButton, active: isTextBackgroundEnabled)
        setToggleHighlight(textStrokeButton, active: isTextStrokeEnabled)
        magnifierShapeSegment.selectedSegment = selectedMagnifierShape == .square ? 1 : 0
        if let index = magnifierFactors.firstIndex(where: { abs($0 - selectedMagnifierFactor) < 0.2 }) {
            magnifierFactorSegment.selectedSegment = index
        }
        setToggleHighlight(magnifierConnectorButton, active: isMagnifierConnectorEnabled)
        updateOpacityControl()
        updateMoreControlStates()
    }

    private func updateMoreControlStates() {
        for (index, ratio) in SelectionAspectRatio.allCases.enumerated() where index < aspectRatioButtons.count {
            setToggleHighlight(aspectRatioButtons[index], active: ratio == selectedAspectRatio)
        }
        setToggleHighlight(exportStyleButton, active: isExportStyleEnabled)
        let unitTitle = L10n.format(
            "toolbar.menu.sizeUnitValue",
            L10n.tr("toolbar.menu.sizeUnit"),
            selectedSizeUnit.rawValue
        )
        sizeUnitButton.title = unitTitle
        sizeUnitButton.setAccessibilityLabel(unitTitle)
    }
}
