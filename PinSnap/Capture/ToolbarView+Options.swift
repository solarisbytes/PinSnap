import AppKit

extension ToolbarView {
    func setupOptionsRow(in root: NSStackView) {
        optionsStack.orientation = .horizontal
        optionsStack.alignment = .centerY
        optionsStack.spacing = 6
        optionsStack.edgeInsets = NSEdgeInsets(top: 1, left: 2, bottom: 1, right: 2)
        root.addArrangedSubview(optionsStack)

        paletteStack.orientation = .horizontal
        paletteStack.alignment = .centerY
        paletteStack.spacing = 4
        optionsStack.addArrangedSubview(paletteStack)
        rebuildColorSwatches()

        setupCustomColorButton()
        setupStyleSegments()
        setupTextAndMagnifierControls()

        opacityLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        opacityLabel.textColor = NSColor(white: 0.9, alpha: 0.9)
        opacityLabel.toolTip = L10n.tr("toolbar.opacity.tooltip")
        optionsStack.addArrangedSubview(opacityLabel)

        configureIconButton(
            resetStyleButton,
            symbol: "arrow.counterclockwise",
            tooltip: L10n.tr("toolbar.resetStyle.tooltip"),
            width: 22,
            height: 22
        )
        resetStyleButton.normalTintColor = NSColor(white: 0.85, alpha: 1)
        resetStyleButton.target = self
        resetStyleButton.action = #selector(resetStylesClicked)
        optionsStack.addArrangedSubview(resetStyleButton)
    }

    private func setupCustomColorButton() {
        configureIconButton(
            customColorButton,
            symbol: "plus.circle",
            tooltip: L10n.tr("toolbar.customColor.addTooltip"),
            width: 22,
            height: 22
        )
        customColorButton.target = self
        customColorButton.action = #selector(customColorClicked)
        optionsStack.addArrangedSubview(customColorButton)
    }

    private func setupStyleSegments() {
        configureSegment(
            widthSegment,
            labels: [L10n.tr("toolbar.width.thin"), L10n.tr("toolbar.size.medium"), L10n.tr("toolbar.width.thick")],
            selected: 1,
            action: #selector(widthChanged(_:))
        )
        configureSegment(
            lineStyleSegment,
            labels: [
                L10n.tr("toolbar.lineStyle.solid"),
                L10n.tr("toolbar.lineStyle.dashed"),
                L10n.tr("toolbar.lineStyle.dotted")
            ],
            selected: 0,
            action: #selector(lineStyleChanged(_:))
        )
        lineStyleSegment.toolTip = L10n.tr("toolbar.lineStyle.tooltip")
        configureSegment(
            arrowStyleSegment,
            labels: [L10n.tr("toolbar.arrowStyle.single"), L10n.tr("toolbar.arrowStyle.double")],
            selected: 0,
            action: #selector(arrowStyleChanged(_:))
        )
        arrowStyleSegment.toolTip = L10n.tr("toolbar.arrowStyle.tooltip")
        configureSegment(
            fillModeSegment,
            labels: [L10n.tr("toolbar.fillMode.stroke"), L10n.tr("toolbar.fillMode.filled")],
            selected: 0,
            action: #selector(fillModeChanged(_:))
        )
        fillModeSegment.toolTip = L10n.tr("toolbar.fillMode.tooltip")
        configureSegment(
            fontSegment,
            labels: [L10n.tr("toolbar.size.small"), L10n.tr("toolbar.size.medium"), L10n.tr("toolbar.size.large")],
            selected: 1,
            action: #selector(fontChanged(_:))
        )
    }

    private func setupTextAndMagnifierControls() {
        configureTextActionButton(
            textBackgroundButton,
            title: L10n.tr("toolbar.textBackground.title"),
            tooltip: L10n.tr("toolbar.textBackground.tooltip")
        )
        textBackgroundButton.target = self
        textBackgroundButton.action = #selector(textBackgroundClicked)
        optionsStack.addArrangedSubview(textBackgroundButton)

        configureTextActionButton(
            textStrokeButton,
            title: L10n.tr("toolbar.fillMode.stroke"),
            tooltip: L10n.tr("toolbar.textStroke.tooltip")
        )
        textStrokeButton.target = self
        textStrokeButton.action = #selector(textStrokeClicked)
        optionsStack.addArrangedSubview(textStrokeButton)

        configureSegment(
            magnifierShapeSegment,
            labels: [L10n.tr("toolbar.magnifierShape.circle"), L10n.tr("toolbar.magnifierShape.square")],
            selected: 0,
            action: #selector(magnifierShapeChanged(_:))
        )
        configureSegment(
            magnifierFactorSegment,
            labels: ["2x", "3x", "4x"],
            selected: 0,
            action: #selector(magnifierFactorChanged(_:))
        )

        configureTextActionButton(
            magnifierConnectorButton,
            title: L10n.tr("toolbar.magnifierConnector.title"),
            tooltip: L10n.tr("toolbar.magnifierConnector.tooltip")
        )
        magnifierConnectorButton.target = self
        magnifierConnectorButton.action = #selector(magnifierConnectorClicked)
        optionsStack.addArrangedSubview(magnifierConnectorButton)
    }

    private func configureSegment(
        _ control: NSSegmentedControl,
        labels: [String],
        selected: Int,
        action: Selector
    ) {
        control.segmentCount = labels.count
        for (index, label) in labels.enumerated() {
            control.setLabel(label, forSegment: index)
        }
        control.controlSize = .small
        control.selectedSegment = selected
        control.target = self
        control.action = action
        optionsStack.addArrangedSubview(control)
    }

    func rebuildColorSwatches() {
        for view in paletteStack.arrangedSubviews {
            paletteStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        colorButtons.removeAll()
        let allColors = basePalette + customPalette
        for (index, color) in allColors.enumerated() {
            let button = NSButton(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
            button.title = ""
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 9
            button.layer?.backgroundColor = color.cgColor
            button.layer?.borderWidth = 1.5
            button.layer?.borderColor = NSColor(white: 1, alpha: 0.4).cgColor
            button.tag = index
            button.target = self
            button.action = #selector(colorButtonClicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 18),
                button.heightAnchor.constraint(equalToConstant: 18)
            ])
            colorButtons.append((color, button))
            paletteStack.addArrangedSubview(button)
        }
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

        let styleTool = (selectedTool == .select ? inspectedAnnotationTool : selectedTool) ?? selectedTool
        updateOptionVisibility(for: styleTool)
        syncOptionValues()
        invalidateIntrinsicContentSize()
    }

    private func updateOptionVisibility(for styleTool: AnnotationTool) {
        let showOptions = styleTool.usesColor || styleTool.usesLineWidth || styleTool.usesFontSize
            || styleTool.usesLineStyle || styleTool.usesArrowStyle || styleTool.usesFillMode
            || styleTool.usesTextStyle || styleTool.usesOpacity || styleTool.usesMagnifierStyle
        optionsStack.isHidden = !showOptions
        paletteStack.isHidden = !styleTool.usesColor
        customColorButton.isHidden = !styleTool.usesColor
        widthSegment.isHidden = !styleTool.usesLineWidth
        lineStyleSegment.isHidden = !styleTool.usesLineStyle || (styleTool.usesFillMode && isShapeFilled)
        arrowStyleSegment.isHidden = !styleTool.usesArrowStyle
        fillModeSegment.isHidden = !styleTool.usesFillMode
        fontSegment.isHidden = !styleTool.usesFontSize
        textBackgroundButton.isHidden = !styleTool.usesTextStyle
        textStrokeButton.isHidden = !styleTool.usesTextStyle
        magnifierShapeSegment.isHidden = !styleTool.usesMagnifierStyle
        magnifierFactorSegment.isHidden = !styleTool.usesMagnifierStyle
        magnifierConnectorButton.isHidden = !styleTool.usesMagnifierStyle
        opacityLabel.isHidden = !styleTool.usesOpacity
        resetStyleButton.isHidden = !showOptions
    }

    private func syncOptionValues() {
        for (color, button) in colorButtons {
            let active = (color == selectedColor)
            button.layer?.borderWidth = active ? 2.5 : 1
            button.layer?.borderColor = active
                ? NSColor.controlAccentColor.cgColor
                : NSColor(white: 1, alpha: 0.45).cgColor
        }
        if let index = lineWidths.firstIndex(where: { abs($0 - selectedLineWidth) < 0.5 }) {
            widthSegment.selectedSegment = index
        }
        if let index = AnnotationLineStyle.allCases.firstIndex(of: selectedLineStyle) {
            lineStyleSegment.selectedSegment = index
        }
        arrowStyleSegment.selectedSegment = selectedArrowStyle == .double ? 1 : 0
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
        opacityLabel.stringValue = "\(Int((min(max(selectedOpacity, 0.1), 1.0) * 100).rounded()))%"
    }

    func setToggleHighlight(_ button: NSButton, active: Bool) {
        button.layer?.backgroundColor = active
            ? NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
            : NSColor.clear.cgColor
    }
}

extension ToolbarView {
    func loadCustomPalette() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.customPaletteDefaultsKey) ?? []
        customPalette = saved.compactMap { ColorConversion.parseHex($0)?.color }.prefix(maxCustomColors).map(\.self)
    }

    func saveCustomPalette() {
        UserDefaults.standard.set(customPalette.map(\.hexString), forKey: Self.customPaletteDefaultsKey)
    }

    func makeSeparator() -> NSView {
        UIComponentFactory.verticalSeparator()
    }

    func configureTextActionButton(_ button: NSButton, title: String, tooltip: String) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.title = title
        button.font = .systemFont(ofSize: 11, weight: .medium)
        button.contentTintColor = .white
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 22),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 34)
        ])
    }

    static func preferredFrame(
        toolbarSize: CGSize,
        forSelection selection: CGRect,
        in bounds: CGRect,
        spacing: CGFloat = 8,
        margin: CGFloat = 6
    ) -> CGRect {
        FloatingPlacement.frameBelowOrAbove(
            size: toolbarSize,
            anchor: selection,
            in: bounds,
            gap: spacing,
            margin: margin,
            alignment: .end
        )
    }
}
