import AppKit

/// Compact floating toolbar below the capture selection (placed above when space is insufficient, always clamped within
/// the current screen).
@MainActor
final class ToolbarView: NSView, NSPopoverDelegate {
    let mode: ToolbarMode
    var selectedTool: AnnotationTool = .select {
        didSet {
            if let group = ToolbarToolGroup.group(containing: selectedTool) {
                lastToolByGroup[group] = selectedTool
            }
            updateControlStates()
        }
    }

    var inspectedAnnotationTool: AnnotationTool? { didSet { updateControlStates() } }
    var selectedColor: SRGBColor = .red { didSet { updateControlStates() } }
    var selectedLineWidth: CGFloat = 4 { didSet { updateControlStates() } }
    var selectedFontSize: CGFloat = 18 { didSet { updateControlStates() } }
    var selectedOpacity: CGFloat = 1.0 { didSet { updateControlStates() } }
    var selectedLineStyle: AnnotationLineStyle = .solid { didSet { updateControlStates() } }
    var selectedArrowStyle: AnnotationArrowStyle = .single { didSet { updateControlStates() } }
    var isShapeFilled = false { didSet { updateControlStates() } }
    var isTextBackgroundEnabled = false { didSet { updateControlStates() } }
    var isTextStrokeEnabled = false { didSet { updateControlStates() } }
    var selectedMagnifierShape: MagnifierShape = .circle { didSet { updateControlStates() } }
    var selectedMagnifierFactor: CGFloat = 2.0 { didSet { updateControlStates() } }
    var isMagnifierConnectorEnabled = true { didSet { updateControlStates() } }
    var selectedAspectRatio: SelectionAspectRatio = .free { didSet { updateControlStates() } }
    var selectedSizeUnit: SizeDisplayUnit = .px { didSet { updateControlStates() } }
    var canUndo = false { didSet { undoButton.isEnabled = canUndo } }
    var canRedo = false { didSet { redoButton.isEnabled = canRedo } }
    var isExportStyleEnabled = false { didSet { updateControlStates() } }

    var onSelectTool: ((AnnotationTool) -> Void)?
    var onSelectColor: ((SRGBColor) -> Void)?
    var onSelectLineWidth: ((CGFloat) -> Void)?
    var onSelectOpacity: ((CGFloat) -> Void)?
    var onEndOpacityAdjustment: (() -> Void)?
    var onSelectFontSize: ((CGFloat) -> Void)?
    var onSelectLineStyle: ((AnnotationLineStyle) -> Void)?
    var onSelectArrowStyle: ((AnnotationArrowStyle) -> Void)?
    var onToggleShapeFilled: ((Bool) -> Void)?
    var onResetStyles: (() -> Void)?
    var onToggleTextBackground: (() -> Void)?
    var onToggleTextStroke: (() -> Void)?
    var onSelectMagnifierShape: ((MagnifierShape) -> Void)?
    var onSelectMagnifierFactor: ((CGFloat) -> Void)?
    var onToggleMagnifierConnector: (() -> Void)?
    var onSelectAspectRatio: ((SelectionAspectRatio) -> Void)?
    var onToggleSizeUnit: (() -> Void)?
    var onEditExactSize: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onOCR: (() -> Void)?
    var onBarcode: (() -> Void)?
    var onToggleExportStyle: (() -> Void)?
    var onScrollCapture: (() -> Void)?
    var onSavePNG: (() -> Void)?
    var onPin: (() -> Void)?
    var onCancel: (() -> Void)?
    var onConfirmCopy: (() -> Void)?
    var onPreferredSizeDidChange: (() -> Void)?

    static let customPaletteDefaultsKey = "annotation.customPaletteHex"

    let stackView = NSStackView()
    let optionsStack = NSStackView()
    let optionsContainer = NSView()
    let mainBarContainer = NSView()
    let paletteStack = NSStackView()
    let paletteSeparator = UIComponentFactory.verticalSeparator(color: HUDStyle.separator, length: 18)
    let resetSeparator = UIComponentFactory.verticalSeparator(color: HUDStyle.separator, length: 18)
    let tooltipController = ToolbarTooltipController()

    var directToolButtons: [AnnotationTool: ToolbarIconButton] = [:]
    var groupToolButtons: [ToolbarToolGroup: ToolbarIconButton] = [:]
    var lastToolByGroup: [ToolbarToolGroup: AnnotationTool] = Dictionary(
        uniqueKeysWithValues: ToolbarToolGroup.allCases.map { ($0, $0.defaultTool) }
    )
    var displayedGroupState: [ToolbarToolGroup: (tool: AnnotationTool, containsSelected: Bool)] = [:]
    var colorButtons: [(color: SRGBColor, button: NSButton)] = []

    let undoButton = ToolbarIconButton()
    let redoButton = ToolbarIconButton()
    let moreButton = ToolbarIconButton()
    let confirmButton = ToolbarIconButton()
    let widthSegment = ToolbarOptionSegmentedControl()
    let lineStyleSegment = ToolbarOptionSegmentedControl()
    let arrowStyleSegment = ToolbarOptionSegmentedControl()
    let fillModeSegment = ToolbarOptionSegmentedControl()
    let resetStyleButton = ToolbarIconButton()
    let fontSegment = ToolbarOptionSegmentedControl()
    let textBackgroundButton = NSButton()
    let textStrokeButton = NSButton()
    let magnifierShapeSegment = ToolbarOptionSegmentedControl()
    let magnifierFactorSegment = ToolbarOptionSegmentedControl()
    let magnifierConnectorButton = NSButton()
    let opacityButton = NSButton()
    let opacityPopover = NSPopover()
    let opacityPopoverController = OpacityPopoverController()
    let customColorButton = ToolbarIconButton()

    let basePalette: [SRGBColor] = [.red, .orange, .yellow, .green, .blue, .white, .black]
    var customPalette: [SRGBColor] = []
    let maxCustomColors = 5
    let lineWidths: [CGFloat] = [2, 4, 7]
    let fontSizes: [CGFloat] = [14, 18, 26]
    let magnifierFactors: [CGFloat] = [2.0, 3.0, 4.0]
    var trackedButtons: [ToolbarIconButton] = []

    init(frame frameRect: NSRect, mode: ToolbarMode = .capture) {
        self.mode = mode
        let initialSize = frameRect.width >= 1 && frameRect.height >= 1 ? frameRect.size : CGSize(
            width: 624,
            height: 40
        )
        super.init(frame: CGRect(origin: frameRect.origin, size: initialSize))
        loadCustomPalette()
        setupUI()
        updateControlStates()
        if frameRect.width < 1 || frameRect.height < 1 { frame.size = fittingSize }
    }

    override convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, mode: .capture)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidHide() {
        super.viewDidHide()
        dismissTransientUI()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            dismissTransientUI()
        }
    }

    func cleanup() {
        onPreferredSizeDidChange = nil
        if opacityPopover.isShown { opacityPopover.performClose(nil) }
        resetHoverStates()
        tooltipController.cleanup()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        return containsToolbarPoint(localPoint) ? super.hitTest(point) : nil
    }
}

extension ToolbarView {
    private enum ToolSlot {
        case direct(AnnotationTool)
        case group(ToolbarToolGroup)
    }

    private func setupUI() {
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false

        optionsContainer.translatesAutoresizingMaskIntoConstraints = false
        mainBarContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(optionsContainer)
        addSubview(mainBarContainer)
        configureCapsuleContainer(optionsContainer, cornerRadius: HUDStyle.Radius.large)
        configureCapsuleContainer(mainBarContainer, cornerRadius: HUDStyle.Radius.large)
        setupToolRow(in: mainBarContainer)
        setupOptionsRow(in: optionsContainer)

        let mainInsets = ToolbarLayoutMetrics.mainBarInsets
        let mainWidth = stackView.fittingSize.width + mainInsets.left + mainInsets.right
        let mainHeight = stackView.fittingSize.height + mainInsets.top + mainInsets.bottom
        let mainWidthConstraint = mainBarContainer.widthAnchor.constraint(equalToConstant: mainWidth)
        mainWidthConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        let mainHeightConstraint = mainBarContainer.heightAnchor.constraint(equalToConstant: mainHeight)
        mainHeightConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        let optionsLeading = optionsContainer.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor)
        optionsLeading.priority = ToolbarLayoutMetrics.compressiblePriority
        NSLayoutConstraint.activate([
            mainBarContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            mainBarContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            mainWidthConstraint,
            mainHeightConstraint,
            optionsContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            optionsContainer.bottomAnchor.constraint(
                equalTo: mainBarContainer.topAnchor,
                constant: -ToolbarLayoutMetrics.capsuleSpacing
            ),
            optionsLeading
        ])
    }

    private func setupToolRow(in container: NSView) {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 3
        pinStack(stackView, to: container, insets: ToolbarLayoutMetrics.mainBarInsets)

        let slots: [ToolSlot] = [
            .direct(.select),
            .group(.shape),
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
        button.showsDropdownIndicator = true
        button.tag = ToolbarToolGroup.allCases.firstIndex(of: group) ?? 0
        button.target = self
        button.action = #selector(groupButtonClicked(_:))
        button.onRightClick = { [weak self, group] anchor in
            self?.showGroupMenu(for: group, relativeTo: anchor)
        }
        button.onDropdownBadgeClick = { [weak self, group] anchor in
            self?.showGroupMenu(for: group, relativeTo: anchor)
        }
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
            } else if isOwnColorPanelVisible {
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
