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
    var selectedTool: AnnotationTool = .select { didSet { updateControlStates() } }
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
    var isExportStyleEnabled = false { didSet { updateExportStyleButton() } }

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
    var onCycleAspectRatio: (() -> Void)?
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

    static let customPaletteDefaultsKey = "annotation.customPaletteHex"
    weak static var activeColorPanelOwner: ToolbarView?
    static var savedColorPanelLevel: NSWindow.Level?
    static var savedColorPanelCollectionBehavior: NSWindow.CollectionBehavior?
    let stackView = NSStackView()
    let optionsStack = NSStackView()
    let paletteStack = NSStackView()
    var toolButtons: [AnnotationTool: NSButton] = [:]
    var colorButtons: [(color: SRGBColor, button: NSButton)] = []
    let undoButton = NSButton()
    let redoButton = NSButton()
    let exportStyleButton = NSButton()
    let aspectRatioButton = NSButton()
    let sizeUnitButton = NSButton()
    let exactSizeButton = NSButton()
    let widthSegment = NSSegmentedControl()
    let lineStyleSegment = NSSegmentedControl()
    let arrowStyleSegment = NSSegmentedControl()
    let fillModeSegment = NSSegmentedControl()
    let resetStyleButton = NSButton()
    let fontSegment = NSSegmentedControl()
    let textBackgroundButton = NSButton()
    let textStrokeButton = NSButton()
    let magnifierShapeSegment = NSSegmentedControl()
    let magnifierFactorSegment = NSSegmentedControl()
    let magnifierConnectorButton = NSButton()
    let opacityLabel = NSTextField(labelWithString: "100%")
    let customColorButton = NSButton()

    let basePalette: [SRGBColor] = [.red, .orange, .yellow, .green, .blue, .white, .black]
    var customPalette: [SRGBColor] = []
    let maxCustomColors = 5
    let lineWidths: [CGFloat] = [2, 4, 7]
    let fontSizes: [CGFloat] = [14, 18, 26]
    let magnifierFactors: [CGFloat] = [2.0, 3.0, 4.0]

    init(frame frameRect: NSRect, mode: ToolbarMode = .capture) {
        self.mode = mode
        let initialSize = frameRect.width >= 1 && frameRect.height >= 1
            ? frameRect.size
            : CGSize(width: 800, height: 60)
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

    private struct ToolSpec {
        let tool: AnnotationTool
        let symbol: String
        let tooltip: String
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor(white: 0.14, alpha: 0.94).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 4
        root.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        setupToolRow(in: root)
        setupOptionsRow(in: root)
    }

    private func setupToolRow(in root: NSStackView) {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 2
        root.addArrangedSubview(stackView)

        let toolSpecs: [ToolSpec] = [
            .init(tool: .select, symbol: "cursorarrow", tooltip: L10n.tr("toolbar.tool.select")),
            .init(tool: .rectangle, symbol: "rectangle", tooltip: L10n.tr("toolbar.tool.rectangle")),
            .init(
                tool: .roundedRectangle,
                symbol: "rectangle.roundedtop",
                tooltip: L10n.tr("toolbar.tool.roundedRectangle")
            ),
            .init(tool: .ellipse, symbol: "circle", tooltip: L10n.tr("toolbar.tool.ellipse")),
            .init(tool: .line, symbol: "line.diagonal", tooltip: L10n.tr("toolbar.tool.line")),
            .init(tool: .arrow, symbol: "arrow.up.right", tooltip: L10n.tr("toolbar.tool.arrow")),
            .init(tool: .freehand, symbol: "pencil", tooltip: L10n.tr("toolbar.tool.freehand")),
            .init(tool: .highlighter, symbol: "highlighter", tooltip: L10n.tr("toolbar.tool.highlighter")),
            .init(tool: .text, symbol: "textformat", tooltip: L10n.tr("toolbar.tool.text")),
            .init(tool: .stepCounter, symbol: "1.circle", tooltip: L10n.tr("toolbar.tool.stepCounter")),
            .init(tool: .magnifier, symbol: "magnifyingglass.circle", tooltip: L10n.tr("toolbar.tool.magnifier")),
            .init(tool: .mosaic, symbol: "checkerboard.rectangle", tooltip: L10n.tr("toolbar.tool.mosaic")),
            .init(tool: .blur, symbol: "aqi.medium", tooltip: L10n.tr("toolbar.tool.blur")),
            .init(tool: .eraser, symbol: "eraser", tooltip: L10n.tr("toolbar.tool.eraser"))
        ]
        for spec in toolSpecs {
            let button = makeIconButton(symbol: spec.symbol, tooltip: spec.tooltip)
            button.tag = AnnotationTool.allCases.firstIndex(of: spec.tool) ?? 0
            button.target = self
            button.action = #selector(toolButtonClicked(_:))
            toolButtons[spec.tool] = button
            stackView.addArrangedSubview(button)
        }
        stackView.addArrangedSubview(makeSeparator())
        addHistoryAndSizeButtons()
        stackView.addArrangedSubview(makeSeparator())
        addActionButtons()
    }

    private func addHistoryAndSizeButtons() {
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

        guard mode == .capture else { return }
        stackView.addArrangedSubview(makeSeparator())

        configureTextActionButton(
            aspectRatioButton,
            title: L10n.tr("toolbar.aspect.free"),
            tooltip: L10n.tr("toolbar.aspect.tooltip")
        )
        aspectRatioButton.target = self
        aspectRatioButton.action = #selector(aspectRatioClicked)
        stackView.addArrangedSubview(aspectRatioButton)

        configureTextActionButton(sizeUnitButton, title: "px", tooltip: L10n.tr("toolbar.sizeUnit.tooltip"))
        sizeUnitButton.target = self
        sizeUnitButton.action = #selector(sizeUnitClicked)
        stackView.addArrangedSubview(sizeUnitButton)

        configureIconButton(exactSizeButton, symbol: "ruler", tooltip: L10n.tr("toolbar.exactSize.tooltip"))
        exactSizeButton.target = self
        exactSizeButton.action = #selector(exactSizeClicked)
        stackView.addArrangedSubview(exactSizeButton)
    }

    private func addActionButtons() {
        if mode == .capture {
            addActionIcon(
                symbol: "text.viewfinder",
                tooltip: L10n.tr("toolbar.ocr.tooltip"),
                action: #selector(ocrClicked)
            )
            addActionIcon(
                symbol: "qrcode.viewfinder",
                tooltip: L10n.tr("toolbar.barcode.tooltip"),
                action: #selector(barcodeClicked)
            )
            configureIconButton(
                exportStyleButton,
                symbol: "square.on.square.dashed",
                tooltip: L10n.tr("toolbar.exportStyle.tooltip")
            )
            exportStyleButton.target = self
            exportStyleButton.action = #selector(exportStyleClicked)
            stackView.addArrangedSubview(exportStyleButton)
            addActionIcon(
                symbol: "rectangle.expand.vertical",
                tooltip: L10n.tr("toolbar.scrollCapture.tooltip"),
                action: #selector(scrollCaptureClicked)
            )
            addActionIcon(
                symbol: "square.and.arrow.down",
                tooltip: L10n.tr("toolbar.save.tooltip"),
                action: #selector(saveClicked)
            )
            addActionIcon(symbol: "pin.fill", tooltip: L10n.tr("toolbar.pin.tooltip"), action: #selector(pinClicked))
        }
        let cancelTip = mode == .pinAnnotation
            ? L10n.tr("toolbar.cancelAnnotation")
            : L10n.tr("toolbar.cancel")
        let doneTip = mode == .pinAnnotation
            ? L10n.tr("toolbar.doneAnnotation")
            : L10n.tr("toolbar.done")
        addActionIcon(symbol: "xmark", tooltip: cancelTip, action: #selector(cancelClicked))
        let doneBtn = makeIconButton(symbol: "checkmark", tooltip: doneTip)
        doneBtn.contentTintColor = .systemGreen
        doneBtn.target = self
        doneBtn.action = #selector(doneClicked)
        stackView.addArrangedSubview(doneBtn)
    }

    private func addActionIcon(symbol: String, tooltip: String, action: Selector) {
        let btn = makeIconButton(symbol: symbol, tooltip: tooltip)
        btn.target = self
        btn.action = action
        stackView.addArrangedSubview(btn)
    }

    private func makeIconButton(symbol: String, tooltip: String) -> NSButton {
        let button = NSButton()
        configureIconButton(button, symbol: symbol, tooltip: tooltip)
        return button
    }

    private func configureIconButton(_ button: NSButton, symbol: String, tooltip: String) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 28),
            button.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    private func makeSeparator() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 1),
            view.heightAnchor.constraint(equalToConstant: 18)
        ])
        return view
    }

    static func preferredFrame(
        toolbarSize: CGSize,
        forSelection selection: CGRect,
        in bounds: CGRect,
        spacing: CGFloat = 8,
        margin: CGFloat = 6
    ) -> CGRect {
        var originY = selection.minY - spacing - toolbarSize.height
        if originY < bounds.minY + margin { originY = selection.maxY + spacing }
        if originY + toolbarSize.height > bounds.maxY - margin { originY = bounds.minY + margin }
        let originX = min(
            max(selection.maxX - toolbarSize.width, bounds.minX + margin),
            max(bounds.minX + margin, bounds.maxX - toolbarSize.width - margin)
        )
        return CGRect(origin: CGPoint(x: originX, y: originY), size: toolbarSize)
    }
}
