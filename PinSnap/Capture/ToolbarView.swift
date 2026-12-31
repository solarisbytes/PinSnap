import AppKit

/// Compact floating toolbar below the capture selection (placed above when space is insufficient, always clamped within
/// the current screen).
@MainActor
final class ToolbarView: NSView {
    let mode: ToolbarMode
    private var isUpdatingBatch = false

    func performBatchUpdate(_ updates: () -> Void) {
        let wasUpdating = isUpdatingBatch
        isUpdatingBatch = true
        updates()
        isUpdatingBatch = wasUpdating
        if !wasUpdating {
            updateControlStates()
        }
    }

    private func didChangeControlState() {
        if !isUpdatingBatch {
            updateControlStates()
        }
    }

    var selectedTool: AnnotationTool = .select {
        didSet {
            if oldValue == selectedTool {
                didChangeControlState()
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
            didChangeControlState()
        }
    }

    var inspectedAnnotationTool: AnnotationTool? {
        didSet {
            if inspectedAnnotationTool != nil {
                suppressesInspectedAutoPresentation = false
            }
            if selectedTool == .select {
                if let tool = inspectedAnnotationTool, tool.usesStyleOptions {
                    if case .tool = presentedSubToolbar {
                        presentedSubToolbar = .tool(tool)
                        didChangeControlState()
                        return
                    }
                } else if case .tool = presentedSubToolbar {
                    dismissSubToolbar()
                }
            }
            didChangeControlState()
        }
    }

    var selectedColor: SRGBColor = .red { didSet { didChangeControlState() } }
    var selectedLineWidth: CGFloat = 4 { didSet { didChangeControlState() } }
    var selectedFontSize: CGFloat = 18 { didSet { didChangeControlState() } }
    var selectedOpacity: CGFloat = 1.0 { didSet { didChangeControlState() } }
    var selectedLineStyle: AnnotationLineStyle = .solid { didSet { didChangeControlState() } }
    var selectedArrowStyle: AnnotationArrowStyle = .tapered { didSet { didChangeControlState() } }
    var isShapeFilled = false { didSet { didChangeControlState() } }
    var isTextBackgroundEnabled = false { didSet { didChangeControlState() } }
    var isTextStrokeEnabled = false { didSet { didChangeControlState() } }
    var selectedMagnifierShape: MagnifierShape = .circle { didSet { didChangeControlState() } }
    var selectedMagnifierFactor: CGFloat = 2.0 { didSet { didChangeControlState() } }
    var isMagnifierConnectorEnabled = true { didSet { didChangeControlState() } }
    var selectedAspectRatio: SelectionAspectRatio = .free { didSet { didChangeControlState() } }
    var selectedSizeUnit: SizeDisplayUnit = .px { didSet { didChangeControlState() } }
    var canUndo = false { didSet { undoButton.isEnabled = canUndo } }
    var canRedo = false { didSet { redoButton.isEnabled = canRedo } }
    var isExportStyleEnabled = false { didSet { didChangeControlState() } }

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
    let textBackgroundButton = ToolbarTextButton()
    let textStrokeButton = ToolbarTextButton()
    let magnifierShapeSegment = ToolbarOptionSegmentedControl()
    let magnifierFactorSegment = ToolbarOptionSegmentedControl()
    let magnifierConnectorButton = ToolbarTextButton()
    let opacityControl = NSView()
    let opacitySlider = OpacitySlider()
    let opacityValueLabel = NSTextField(labelWithString: "100%")
    let customColorButton = ToolbarIconButton()
    let exportStyleButton = ToolbarTextButton()
    let sizeUnitButton = ToolbarTextButton()
    let exactSizeButton = ToolbarTextButton()
    let barcodeButton = ToolbarTextButton()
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

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false).nsCursor)
    }
}
