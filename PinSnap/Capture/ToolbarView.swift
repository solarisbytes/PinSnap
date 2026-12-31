import AppKit

/// Compact floating toolbar below the capture selection (placed above when space is insufficient, always clamped within
/// the current screen).
@MainActor
final class ToolbarView: NSView {
    let mode: ToolbarMode
    var selectedTool: AnnotationTool = .select {
        didSet {
            if oldValue == selectedTool {
                updateControlStates()
                return
            }
            suppressesInspectedAutoPresentation = false
            if let group = ToolbarToolGroup.group(containing: selectedTool) {
                lastToolByGroup[group] = selectedTool
            }
            if let presentedSubToolbar {
                switch presentedSubToolbar {
                case let .tool(shown) where shown != selectedTool:
                    dismissSubToolbar()
                case let .group(group) where !group.contains(selectedTool):
                    dismissSubToolbar()
                case .more:
                    dismissSubToolbar()
                default:
                    break
                }
            }
            updateControlStates()
        }
    }

    var inspectedAnnotationTool: AnnotationTool? {
        didSet {
            suppressesInspectedAutoPresentation = false
            if selectedTool == .select {
                if let tool = inspectedAnnotationTool, tool.usesStyleOptions {
                    if case .tool = presentedSubToolbar {
                        presentedSubToolbar = .tool(tool)
                        updateControlStates()
                        return
                    }
                } else if case .tool = presentedSubToolbar {
                    dismissSubToolbar()
                }
            }
            updateControlStates()
        }
    }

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
    let variantContainer = NSView()
    let variantStack = NSStackView()
    let moreContainer = NSView()
    let moreStack = NSStackView()
    let subToolbarContentView = ToolbarSubToolbarContentView()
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
    let opacityControl = NSView()
    let opacitySlider = OpacitySlider()
    let opacityValueLabel = NSTextField(labelWithString: "100%")
    let customColorButton = ToolbarIconButton()
    let exportStyleButton = NSButton()
    let sizeUnitButton = NSButton()
    let exactSizeButton = NSButton()
    let barcodeButton = NSButton()
    var aspectRatioButtons: [NSButton] = []
    var variantButtons: [AnnotationTool: ToolbarIconButton] = [:]
    var displayedVariantGroup: ToolbarToolGroup?
    var presentedSubToolbar: ToolbarSubToolbarPresentation?
    var suppressesInspectedAutoPresentation = false
    var subToolbarPanel: ToolbarSubToolbarPanel?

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
        dismissSubToolbar()
        subToolbarPanel?.orderOut(nil)
        subToolbarPanel?.close()
        subToolbarPanel = nil
        resetHoverStates()
        tooltipController.cleanup()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        return containsToolbarPoint(localPoint) ? super.hitTest(point) : nil
    }
}
