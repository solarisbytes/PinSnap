import AppKit

extension ToolbarView {
    func setupOptionsRow(in container: NSView) {
        optionsStack.orientation = .horizontal
        optionsStack.alignment = .centerY
        optionsStack.spacing = 8
        pinStack(optionsStack, to: container, insets: ToolbarLayoutMetrics.optionsInsets)

        paletteStack.orientation = .horizontal
        paletteStack.alignment = .centerY
        paletteStack.spacing = 0
        paletteStack.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        optionsStack.addArrangedSubview(paletteStack)
        rebuildColorSwatches()

        setupCustomColorButton()
        optionsStack.addArrangedSubview(paletteSeparator)
        setupStyleSegments()
        setupTextAndMagnifierControls()

        opacityLabel.font = .systemFont(ofSize: 11, weight: .medium)
        opacityLabel.textColor = NSColor(white: 1, alpha: 0.86)
        opacityLabel.alignment = .center
        opacityLabel.drawsBackground = true
        opacityLabel.backgroundColor = NSColor(white: 1, alpha: 0.06)
        opacityLabel.wantsLayer = true
        opacityLabel.layer?.cornerRadius = 7
        opacityLabel.toolTip = L10n.tr("toolbar.opacity.tooltip")
        opacityLabel.translatesAutoresizingMaskIntoConstraints = false
        opacityLabel.setContentCompressionResistancePriority(
            ToolbarLayoutMetrics.compressiblePriority,
            for: .horizontal
        )
        opacityLabel.setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .vertical)
        let opacityWidth = opacityLabel.widthAnchor.constraint(equalToConstant: 46)
        opacityWidth.priority = ToolbarLayoutMetrics.compressiblePriority
        let opacityHeight = opacityLabel.heightAnchor.constraint(equalToConstant: 28)
        opacityHeight.priority = ToolbarLayoutMetrics.compressiblePriority
        NSLayoutConstraint.activate([opacityWidth, opacityHeight])
        optionsStack.addArrangedSubview(opacityLabel)
        optionsStack.addArrangedSubview(resetSeparator)

        configureIconButton(
            resetStyleButton,
            symbol: "arrow.counterclockwise",
            tooltip: L10n.tr("toolbar.resetStyle.tooltip"),
            width: 26,
            height: 26
        )
        resetStyleButton.normalTintColor = NSColor(white: 1, alpha: 0.68)
        resetStyleButton.target = self
        resetStyleButton.action = #selector(resetStylesClicked)
        addIconButton(resetStyleButton, to: optionsStack)
    }

    private func setupCustomColorButton() {
        configureIconButton(
            customColorButton,
            symbol: "plus.circle",
            tooltip: L10n.tr("toolbar.customColor.addTooltip"),
            width: 26,
            height: 26
        )
        customColorButton.image = ToolbarIconLibrary.customColorImage()
        customColorButton.target = self
        customColorButton.action = #selector(customColorClicked)
        addIconButton(customColorButton, to: paletteStack)
    }

    private func setupStyleSegments() {
        let widthLabels = [
            L10n.tr("toolbar.width.thin"), L10n.tr("toolbar.size.medium"), L10n.tr("toolbar.width.thick")
        ]
        configureSegment(
            widthSegment,
            labels: widthLabels,
            selected: 1,
            action: #selector(widthChanged(_:))
        )
        applySegmentImages(
            widthSegment,
            images: [
                ToolbarIconLibrary.strokeWidthImage(1.4),
                ToolbarIconLibrary.strokeWidthImage(2.8),
                ToolbarIconLibrary.strokeWidthImage(4.6)
            ],
            accessibilityLabels: widthLabels,
            segmentWidth: 28
        )
        widthSegment.toolTip = widthLabels.joined(separator: " / ")
        widthSegment.setAccessibilityLabel(widthSegment.toolTip)
        setupLineAndFillSegments()
    }

    private func setupLineAndFillSegments() {
        let lineStyleLabels = [
            L10n.tr("toolbar.lineStyle.solid"),
            L10n.tr("toolbar.lineStyle.dashed"),
            L10n.tr("toolbar.lineStyle.dotted")
        ]
        configureSegment(
            lineStyleSegment,
            labels: lineStyleLabels,
            selected: 0,
            action: #selector(lineStyleChanged(_:))
        )
        applySegmentImages(
            lineStyleSegment,
            images: [
                ToolbarIconLibrary.lineStyleImage(dashPattern: nil),
                ToolbarIconLibrary.lineStyleImage(dashPattern: [5, 4]),
                ToolbarIconLibrary.lineStyleImage(dashPattern: [0.1, 4.5])
            ],
            accessibilityLabels: lineStyleLabels,
            segmentWidth: 28
        )
        lineStyleSegment.toolTip = L10n.tr("toolbar.lineStyle.tooltip")
        lineStyleSegment.setAccessibilityLabel(lineStyleSegment.toolTip)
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
        addOptionsControl(textBackgroundButton, action: #selector(textBackgroundClicked))

        configureTextActionButton(
            textStrokeButton,
            title: L10n.tr("toolbar.fillMode.stroke"),
            tooltip: L10n.tr("toolbar.textStroke.tooltip")
        )
        addOptionsControl(textStrokeButton, action: #selector(textStrokeClicked))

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
        addOptionsControl(magnifierConnectorButton, action: #selector(magnifierConnectorClicked))
    }

    private func addOptionsControl(_ control: NSControl, action: Selector) {
        control.target = self
        control.action = action
        optionsStack.addArrangedSubview(control)
    }

    private func configureSegment(
        _ control: NSSegmentedControl,
        labels: [String],
        selected: Int,
        action: Selector
    ) {
        control.segmentCount = labels.count
        let labelFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        for (index, label) in labels.enumerated() {
            control.setLabel(label, forSegment: index)
            let textWidth = (label as NSString).size(withAttributes: [.font: labelFont]).width
            control.setWidth(max(34, ceil(textWidth) + 18), forSegment: index)
        }
        control.controlSize = .regular
        control.selectedSegment = selected
        control.target = self
        control.action = action
        (control as? ToolbarOptionSegmentedControl)?.refreshLayout()
        optionsStack.addArrangedSubview(control)
    }

    func rebuildColorSwatches() {
        let customSlot = customColorButton.superview as? ToolbarButtonSlotView
        if let customSlot { paletteStack.removeArrangedSubview(customSlot) }
        for view in paletteStack.arrangedSubviews {
            paletteStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        colorButtons.removeAll()
        let allColors = basePalette + customPalette
        for (index, color) in allColors.enumerated() {
            let button = ToolbarColorSwatchButton(color: color)
            button.frame = CGRect(x: 0, y: 0, width: 25, height: 26)
            button.tag = index
            button.target = self
            button.action = #selector(colorButtonClicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .horizontal)
            button.setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .vertical)
            let swatchWidth = button.widthAnchor.constraint(equalToConstant: 25)
            swatchWidth.priority = ToolbarLayoutMetrics.compressiblePriority
            let swatchHeight = button.heightAnchor.constraint(equalToConstant: 26)
            swatchHeight.priority = ToolbarLayoutMetrics.compressiblePriority
            NSLayoutConstraint.activate([swatchWidth, swatchHeight])
            colorButtons.append((color, button))
            paletteStack.addArrangedSubview(button)
        }
        if let customSlot { paletteStack.addArrangedSubview(customSlot) }
        invalidateIntrinsicContentSize()
        onPreferredSizeDidChange?()
    }

    private func applySegmentImages(
        _ control: NSSegmentedControl,
        images: [NSImage?],
        accessibilityLabels: [String],
        segmentWidth: CGFloat
    ) {
        for index in 0 ..< control.segmentCount where index < images.count {
            control.setLabel("", forSegment: index)
            images[index]?.accessibilityDescription = accessibilityLabels[index]
            control.setImage(images[index], forSegment: index)
            control.setWidth(segmentWidth, forSegment: index)
        }
        (control as? ToolbarOptionSegmentedControl)?.refreshLayout()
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
        optionsContainer.isHidden = !showOptions
        paletteStack.isHidden = !styleTool.usesColor
        customColorButton.isHidden = !styleTool.usesColor
        paletteSeparator.isHidden = !styleTool.usesColor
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
        resetSeparator.isHidden = !showOptions
        resetStyleButton.isHidden = !showOptions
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
            ? NSColor(white: 1, alpha: 0.16).cgColor
            : NSColor(white: 1, alpha: 0.055).cgColor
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
        UIComponentFactory.verticalSeparator(color: NSColor(white: 1, alpha: 0.12), length: 18)
    }

    func configureTextActionButton(_ button: NSButton, title: String, tooltip: String) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.title = title
        button.font = .systemFont(ofSize: 11, weight: .medium)
        button.contentTintColor = NSColor(white: 1, alpha: 0.86)
        button.layer?.backgroundColor = NSColor(white: 1, alpha: 0.055).cgColor
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .horizontal)
        button.setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .vertical)
        let buttonHeight = button.heightAnchor.constraint(equalToConstant: 26)
        buttonHeight.priority = ToolbarLayoutMetrics.compressiblePriority
        let buttonWidth = button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
        buttonWidth.priority = ToolbarLayoutMetrics.compressiblePriority
        NSLayoutConstraint.activate([buttonHeight, buttonWidth])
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
            alignment: .end,
            clampsSize: true
        )
    }
}
