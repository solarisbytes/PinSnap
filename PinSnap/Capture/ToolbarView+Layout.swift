import AppKit

extension ToolbarView {
    private enum ToolSlot {
        case direct(AnnotationTool)
        case group(ToolbarToolGroup)
    }

    func setupUI() {
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false

        mainBarContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainBarContainer)
        configureCapsuleContainer(mainBarContainer, cornerRadius: HUDStyle.Radius.large)
        setupToolRow(in: mainBarContainer)
        setupOptionsRow(in: optionsContainer)
        setupSubToolbarContent()

        let mainInsets = ToolbarLayoutMetrics.mainBarInsets
        let mainWidth = stackView.fittingSize.width + mainInsets.left + mainInsets.right
        let mainHeight = stackView.fittingSize.height + mainInsets.top + mainInsets.bottom
        let mainWidthConstraint = mainBarContainer.widthAnchor.constraint(equalToConstant: mainWidth)
        mainWidthConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        let mainHeightConstraint = mainBarContainer.heightAnchor.constraint(equalToConstant: mainHeight)
        mainHeightConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        NSLayoutConstraint.activate([
            mainBarContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            mainBarContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            mainWidthConstraint,
            mainHeightConstraint
        ])
    }

    private func setupToolRow(in container: NSView) {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 3
        pinStack(stackView, to: container, insets: ToolbarLayoutMetrics.mainBarInsets)

        let slots: [ToolSlot] = [
            .direct(.select),
            .direct(.rectangle),
            .direct(.ellipse),
            .direct(.arrow),
            .group(.brush),
            .direct(.text),
            .group(.privacy),
            .group(.extras),
            .direct(.eraser)
        ]

        for slot in slots {
            switch slot {
            case let .direct(tool):
                let button = makeIconButton(
                    image: ToolbarIconLibrary.icon(
                        for: tool,
                        accessibilityDescription: ToolbarIconLibrary.tooltip(for: tool)
                    ),
                    tooltip: ToolbarIconLibrary.tooltip(for: tool)
                )
                button.tag = AnnotationTool.allCases.firstIndex(of: tool) ?? 0
                button.target = self
                button.action = #selector(toolButtonClicked(_:))
                directToolButtons[tool] = button
                addIconButton(button, to: stackView)
            case let .group(group):
                let button = makeGroupButton(for: group)
                groupToolButtons[group] = button
                addIconButton(button, to: stackView)
            }
        }

        stackView.addArrangedSubview(makeSeparator())
        addHistoryButtons()
        stackView.addArrangedSubview(makeSeparator())
        addActionButtons()
    }

    private func makeGroupButton(for group: ToolbarToolGroup) -> ToolbarIconButton {
        let initialTool = lastToolByGroup[group] ?? group.defaultTool
        let tooltip = ToolbarIconLibrary.groupTooltip(for: group, activeTool: initialTool)
        let button = makeIconButton(
            image: ToolbarIconLibrary.icon(for: initialTool, accessibilityDescription: tooltip),
            tooltip: tooltip,
            width: 34
        )
        button.tag = ToolbarToolGroup.allCases.firstIndex(of: group) ?? 0
        button.target = self
        button.action = #selector(groupButtonClicked(_:))
        return button
    }

    private func addHistoryButtons() {
        configureIconButton(undoButton, symbol: "arrow.uturn.backward", tooltip: L10n.tr("toolbar.undo"))
        undoButton.target = self
        undoButton.action = #selector(undoClicked)
        undoButton.isEnabled = false
        addIconButton(undoButton, to: stackView)

        configureIconButton(redoButton, symbol: "arrow.uturn.forward", tooltip: L10n.tr("toolbar.redo"))
        redoButton.target = self
        redoButton.action = #selector(redoClicked)
        redoButton.isEnabled = false
        addIconButton(redoButton, to: stackView)
    }

    private func addActionButtons() {
        if mode == .capture {
            addActionIcon(
                symbol: "text.viewfinder",
                tooltip: L10n.tr("toolbar.ocr.tooltip"),
                action: #selector(ocrClicked)
            )
            addActionIcon(
                symbol: "arrow.up.and.down.square",
                tooltip: L10n.tr("toolbar.scrollCapture.tooltip"),
                action: #selector(scrollCaptureClicked)
            )
            configureIconButton(moreButton, symbol: "ellipsis.circle", tooltip: L10n.tr("toolbar.more.tooltip"))
            moreButton.target = self
            moreButton.action = #selector(moreButtonClicked(_:))
            addIconButton(moreButton, to: stackView)
            addActionIcon(
                symbol: "square.and.arrow.down",
                tooltip: L10n.tr("toolbar.save.tooltip"),
                action: #selector(saveClicked)
            )
            addActionIcon(symbol: "pin.fill", tooltip: L10n.tr("toolbar.pin.tooltip"), action: #selector(pinClicked))
            stackView.addArrangedSubview(makeSeparator())
        }
        let cancelTip = mode == .pinAnnotation ? L10n.tr("toolbar.cancelAnnotation") : L10n.tr("toolbar.cancel")
        let doneTip = mode == .pinAnnotation ? L10n.tr("toolbar.doneAnnotation") : L10n.tr("toolbar.done")
        addActionIcon(symbol: "xmark", tooltip: cancelTip, action: #selector(cancelClicked))
        configureIconButton(
            confirmButton,
            image: ToolbarIconLibrary.symbolImage("checkmark", accessibilityDescription: doneTip),
            tooltip: doneTip,
            width: 32,
            height: 30
        )
        confirmButton.isProminent = true
        confirmButton.target = self
        confirmButton.action = #selector(doneClicked)
        addIconButton(confirmButton, to: stackView)
    }

    private func addActionIcon(symbol: String, tooltip: String, action: Selector) {
        let button = makeIconButton(
            image: ToolbarIconLibrary.symbolImage(symbol, accessibilityDescription: tooltip),
            tooltip: tooltip
        )
        button.target = self
        button.action = action
        addIconButton(button, to: stackView)
    }

    func addIconButton(_ button: ToolbarIconButton, to stack: NSStackView) {
        let slot = ToolbarButtonSlotView(button: button, size: button.preferredButtonSize)
        stack.addArrangedSubview(slot)
    }

    func makeIconButton(
        image: NSImage?,
        tooltip: String,
        width: CGFloat = 32,
        height: CGFloat = 30
    ) -> ToolbarIconButton {
        let button = ToolbarIconButton()
        configureIconButton(button, image: image, tooltip: tooltip, width: width, height: height)
        return button
    }

    func configureIconButton(
        _ button: ToolbarIconButton,
        symbol: String,
        tooltip: String,
        width: CGFloat = 32,
        height: CGFloat = 30
    ) {
        configureIconButton(
            button,
            image: ToolbarIconLibrary.symbolImage(symbol, accessibilityDescription: tooltip),
            tooltip: tooltip,
            width: width,
            height: height
        )
    }

    private var isOwnColorPanelVisible: Bool {
        SharedColorPanelCoordinator.shared.owner === self
            && NSColorPanel.sharedColorPanelExists
            && NSColorPanel.shared.isVisible
    }

    private func configureIconButton(
        _ button: ToolbarIconButton,
        image: NSImage?,
        tooltip: String,
        width: CGFloat,
        height: CGFloat
    ) {
        button.image = image
        button.preferredButtonSize = CGSize(width: width, height: height)
        button.tooltipText = tooltip
        button.normalTintColor = .white
        button.onHoverChanged = { [weak self] hoveredButton, isHovered in
            guard let self else { return }
            if !isHovered {
                tooltipController.hide(for: hoveredButton)
            } else if isOwnColorPanelVisible || presentedSubToolbar != nil {
                tooltipController.hide()
            } else {
                tooltipController.scheduleShow(text: hoveredButton.tooltipText, for: hoveredButton)
            }
        }
        button.onInteractionStart = { [weak self] in
            self?.tooltipController.hide()
        }
        trackedButtons.append(button)
    }
}
