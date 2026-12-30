import AppKit

enum ToolbarMode: Equatable, Sendable {
    case capture
    case pinAnnotation
}

/// Compact floating toolbar below the capture selection (placed above when space is insufficient, always clamped within
/// the current screen).
@MainActor
final class ToolbarView: NSView {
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

    let stackView = ToolbarIconStackView()
    let optionsStack = NSStackView()
    let optionsContainer = NSView()
    let mainBarContainer = NSView()
    let paletteStack = NSStackView()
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
    let widthSegment = NSSegmentedControl()
    let lineStyleSegment = NSSegmentedControl()
    let arrowStyleSegment = NSSegmentedControl()
    let fillModeSegment = NSSegmentedControl()
    let resetStyleButton = ToolbarIconButton()
    let fontSegment = NSSegmentedControl()
    let textBackgroundButton = NSButton()
    let textStrokeButton = NSButton()
    let magnifierShapeSegment = NSSegmentedControl()
    let magnifierFactorSegment = NSSegmentedControl()
    let magnifierConnectorButton = NSButton()
    let opacityLabel = NSTextField(labelWithString: "100%")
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
        let initialSize = frameRect.width >= 1 && frameRect.height >= 1
            ? frameRect.size
            : CGSize(width: 590, height: 40)
        super.init(frame: CGRect(origin: frameRect.origin, size: initialSize))
        loadCustomPalette()
        setupUI()
        updateControlStates()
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
        resetHoverStates()
        tooltipController.cleanup()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        containsToolbarPoint(point) ? super.hitTest(point) : nil
    }

    func containsToolbarPoint(_ point: NSPoint) -> Bool {
        for container in [optionsContainer, mainBarContainer] where !container.isHiddenOrHasHiddenAncestor {
            if convert(container.bounds, from: container).contains(point) { return true }
        }
        return false
    }

    func dismissTransientUI() {
        tooltipController.hide()
        resetHoverStates()
    }

    private func resetHoverStates() {
        for button in trackedButtons {
            button.resetHoverState()
        }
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

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .trailing
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        configureCapsuleContainer(optionsContainer, cornerRadius: 12)
        configureCapsuleContainer(mainBarContainer, cornerRadius: 13)
        root.addArrangedSubview(optionsContainer)
        root.addArrangedSubview(mainBarContainer)
        setupToolRow(in: mainBarContainer)
        setupOptionsRow(in: optionsContainer)
    }

    private func setupToolRow(in container: NSView) {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 3
        pinStack(stackView, to: container, insets: NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6))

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
                stackView.addArrangedSubview(button)
            case let .group(group):
                let button = makeGroupButton(for: group)
                groupToolButtons[group] = button
                stackView.addArrangedSubview(button)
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
            width: 32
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
        stackView.addArrangedSubview(undoButton)

        configureIconButton(redoButton, symbol: "arrow.uturn.forward", tooltip: L10n.tr("toolbar.redo"))
        redoButton.target = self
        redoButton.action = #selector(redoClicked)
        redoButton.isEnabled = false
        stackView.addArrangedSubview(redoButton)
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
            configureIconButton(moreButton, symbol: "ellipsis", tooltip: L10n.tr("toolbar.more.tooltip"))
            moreButton.target = self
            moreButton.action = #selector(moreButtonClicked(_:))
            stackView.addArrangedSubview(moreButton)
            addActionIcon(
                symbol: "square.and.arrow.down",
                tooltip: L10n.tr("toolbar.save.tooltip"),
                action: #selector(saveClicked)
            )
            addActionIcon(symbol: "pin.fill", tooltip: L10n.tr("toolbar.pin.tooltip"), action: #selector(pinClicked))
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
        stackView.addArrangedSubview(confirmButton)
    }

    private func addActionIcon(symbol: String, tooltip: String, action: Selector) {
        let button = makeIconButton(
            image: ToolbarIconLibrary.symbolImage(symbol, accessibilityDescription: tooltip),
            tooltip: tooltip
        )
        button.target = self
        button.action = action
        stackView.addArrangedSubview(button)
    }

    func makeIconButton(
        image: NSImage?,
        tooltip: String,
        width: CGFloat = 30,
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
        width: CGFloat = 30,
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
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: width),
            button.heightAnchor.constraint(equalToConstant: height)
        ])
        trackedButtons.append(button)
    }
}
