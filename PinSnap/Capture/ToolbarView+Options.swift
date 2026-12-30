import AppKit

extension ToolbarView {
    func setupOptionsRow(in container: NSView) {
        optionsStack.orientation = .horizontal
        optionsStack.alignment = .centerY
        optionsStack.spacing = 6
        pinStack(optionsStack, to: container, insets: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8))

        paletteStack.orientation = .horizontal
        paletteStack.alignment = .centerY
        paletteStack.spacing = 3
        optionsStack.addArrangedSubview(paletteStack)
        rebuildColorSwatches()

        setupCustomColorButton()
        setupStyleSegments()
        setupTextAndMagnifierControls()

        opacityLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        opacityLabel.textColor = NSColor(white: 1, alpha: 0.86)
        opacityLabel.alignment = .center
        opacityLabel.drawsBackground = true
        opacityLabel.backgroundColor = NSColor(white: 1, alpha: 0.06)
        opacityLabel.wantsLayer = true
        opacityLabel.layer?.cornerRadius = 6
        opacityLabel.toolTip = L10n.tr("toolbar.opacity.tooltip")
        opacityLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            opacityLabel.widthAnchor.constraint(equalToConstant: 44),
            opacityLabel.heightAnchor.constraint(equalToConstant: 24)
        ])
        optionsStack.addArrangedSubview(opacityLabel)

        configureIconButton(
            resetStyleButton,
            symbol: "arrow.counterclockwise",
            tooltip: L10n.tr("toolbar.resetStyle.tooltip"),
            width: 26,
            height: 26
        )
        resetStyleButton.normalTintColor = NSColor(white: 1, alpha: 0.68)
        addOptionsControl(resetStyleButton, action: #selector(resetStylesClicked))
    }

    private func setupCustomColorButton() {
        configureIconButton(
            customColorButton,
            symbol: "plus.circle",
            tooltip: L10n.tr("toolbar.customColor.addTooltip"),
            width: 24,
            height: 24
        )
        addOptionsControl(customColorButton, action: #selector(customColorClicked))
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
                ToolbarIconLibrary.strokeWidthImage(1.5),
                ToolbarIconLibrary.strokeWidthImage(2.6),
                ToolbarIconLibrary.strokeWidthImage(4.2)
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
            let button = ToolbarColorSwatchButton(color: color)
            button.frame = CGRect(x: 0, y: 0, width: 24, height: 24)
            button.tag = index
            button.target = self
            button.action = #selector(colorButtonClicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 24),
                button.heightAnchor.constraint(equalToConstant: 24)
            ])
            colorButtons.append((color, button))
            paletteStack.addArrangedSubview(button)
        }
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
            ? NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
            : NSColor.clear.cgColor
    }
}

extension ToolbarView {
    func configureCapsuleContainer(_ container: NSView, cornerRadius: CGFloat) {
        container.wantsLayer = true
        container.layer?.cornerRadius = cornerRadius
        container.layer?.backgroundColor = NSColor(white: 0.11, alpha: 0.88).cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        container.layer?.shadowColor = NSColor.black.cgColor
        container.layer?.shadowOpacity = 0.32
        container.layer?.shadowRadius = 16
        container.layer?.shadowOffset = CGSize(width: 0, height: -6)
        container.layer?.masksToBounds = false

        let blurView = NSVisualEffectView()
        blurView.material = .hudWindow
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.wantsLayer = true
        blurView.layer?.cornerRadius = cornerRadius
        blurView.layer?.masksToBounds = true
        let tintView = NSView()
        tintView.wantsLayer = true
        tintView.layer?.backgroundColor = NSColor(white: 0.04, alpha: 0.55).cgColor
        tintView.layer?.cornerRadius = cornerRadius
        for subview in [blurView, tintView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                subview.topAnchor.constraint(equalTo: container.topAnchor),
                subview.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
    }

    func pinStack(_ stack: NSStackView, to container: NSView, insets: NSEdgeInsets) {
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom)
        ])
    }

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
        button.contentTintColor = .white
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 24),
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
