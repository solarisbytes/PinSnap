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
        opacityLabel.toolTip = "标注透明度（滚轮调节 10%～100%）"
        optionsStack.addArrangedSubview(opacityLabel)

        resetStyleButton.bezelStyle = .regularSquare
        resetStyleButton.isBordered = false
        resetStyleButton.image = NSImage(
            systemSymbolName: "arrow.counterclockwise",
            accessibilityDescription: "恢复默认标注样式与单位"
        )
        resetStyleButton.imagePosition = .imageOnly
        resetStyleButton.contentTintColor = NSColor(white: 0.85, alpha: 1)
        resetStyleButton.toolTip = "恢复默认标注样式与单位"
        resetStyleButton.target = self
        resetStyleButton.action = #selector(resetStylesClicked)
        resetStyleButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            resetStyleButton.widthAnchor.constraint(equalToConstant: 20),
            resetStyleButton.heightAnchor.constraint(equalToConstant: 20)
        ])
        optionsStack.addArrangedSubview(resetStyleButton)
    }

    private func setupCustomColorButton() {
        customColorButton.bezelStyle = .regularSquare
        customColorButton.isBordered = false
        customColorButton.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "添加自定义颜色")
        customColorButton.imagePosition = .imageOnly
        customColorButton.contentTintColor = .white
        customColorButton.toolTip = "添加自定义颜色到调色板"
        customColorButton.target = self
        customColorButton.action = #selector(customColorClicked)
        customColorButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            customColorButton.widthAnchor.constraint(equalToConstant: 20),
            customColorButton.heightAnchor.constraint(equalToConstant: 20)
        ])
        optionsStack.addArrangedSubview(customColorButton)
    }

    private func setupStyleSegments() {
        configureSegment(widthSegment, labels: ["细", "中", "粗"], selected: 1, action: #selector(widthChanged(_:)))
        configureSegment(
            lineStyleSegment,
            labels: ["实", "虚", "点"],
            selected: 0,
            action: #selector(lineStyleChanged(_:))
        )
        lineStyleSegment.toolTip = "线条样式：实线 / 虚线 / 点线"
        configureSegment(
            arrowStyleSegment,
            labels: ["单向", "双向"],
            selected: 0,
            action: #selector(arrowStyleChanged(_:))
        )
        arrowStyleSegment.toolTip = "箭头样式：单向 / 双向"
        configureSegment(
            fillModeSegment,
            labels: ["描边", "填充"],
            selected: 0,
            action: #selector(fillModeChanged(_:))
        )
        fillModeSegment.toolTip = "形状模式：描边 / 填充"
        configureSegment(fontSegment, labels: ["小", "中", "大"], selected: 1, action: #selector(fontChanged(_:)))
    }

    private func setupTextAndMagnifierControls() {
        configureTextActionButton(textBackgroundButton, title: "底色", tooltip: "切换文字背景填充")
        textBackgroundButton.target = self
        textBackgroundButton.action = #selector(textBackgroundClicked)
        optionsStack.addArrangedSubview(textBackgroundButton)

        configureTextActionButton(textStrokeButton, title: "描边", tooltip: "切换文字描边")
        textStrokeButton.target = self
        textStrokeButton.action = #selector(textStrokeClicked)
        optionsStack.addArrangedSubview(textStrokeButton)

        configureSegment(
            magnifierShapeSegment,
            labels: ["圆", "方"],
            selected: 0,
            action: #selector(magnifierShapeChanged(_:))
        )
        configureSegment(
            magnifierFactorSegment,
            labels: ["2x", "3x", "4x"],
            selected: 0,
            action: #selector(magnifierFactorChanged(_:))
        )

        configureTextActionButton(magnifierConnectorButton, title: "连线", tooltip: "显示/隐藏放大镜指示线")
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
        for (tool, button) in toolButtons {
            setToggleHighlight(button, active: tool == selectedTool)
        }
        let styleTool = (selectedTool == .select ? inspectedAnnotationTool : selectedTool) ?? selectedTool
        updateOptionVisibility(for: styleTool)
        syncOptionValues()
        updateExportStyleButton()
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
        aspectRatioButton.title = selectedAspectRatio.displayTitle
        setToggleHighlight(aspectRatioButton, active: selectedAspectRatio != .free)
        sizeUnitButton.title = selectedSizeUnit.rawValue
    }

    func setToggleHighlight(_ button: NSButton, active: Bool) {
        button.layer?.backgroundColor = active
            ? NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
            : NSColor.clear.cgColor
    }
}
