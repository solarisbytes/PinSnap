import AppKit

@MainActor
struct SelectionOverlayHost {
    let view: NSView
    let originInPrimaryLocal: CGPoint
    let bounds: CGRect
}

@MainActor
final class SelectionView: NSView, NSTextFieldDelegate {
    enum DragMode {
        case newSelection(start: CGPoint)
        case move(startMouse: CGPoint, originalRect: CGRect)
        case resize(handle: SelectionHandle, originalRect: CGRect)
        case drawAnnotation(
            tool: AnnotationTool,
            start: CGPoint,
            current: CGPoint,
            points: [CGPoint],
            isShiftPressed: Bool
        )
        case eraseAnnotations(baseline: [AnnotationItem], lastPoint: CGPoint)
        case moveAnnotation(id: UUID, startMouse: CGPoint, original: AnnotationItem, baseline: [AnnotationItem])
        case resizeAnnotation(
            id: UUID,
            handle: AnnotationControlHandle,
            original: AnnotationItem,
            baseline: [AnnotationItem]
        )
    }

    let sourceImage: CGImage
    let backgroundImage: NSImage
    let imagePixelSize: CGSize
    let screenSize: CGSize

    var selectionRect: CGRect?
    var dragMode: DragMode?
    var hintText: String?
    private var hintGeneration = 0

    // 标注状态（绑定原始截图局部 AppKit point 坐标系）
    var history = AnnotationHistory()
    var activeTool: AnnotationTool = .select
    var activeColor: SRGBColor = .red
    var activeColorFormat: ColorFormat = .hexUpper
    var activeLineWidth: CGFloat = 4
    var activeOpacity: CGFloat = 1.0
    var activeHighlighterOpacity: CGFloat = 0.4
    var activeLineStyle: AnnotationLineStyle = .solid
    var activeArrowStyle: AnnotationArrowStyle = .single
    var activeShapeFilled = false
    var activeTextBackgroundEnabled = false
    var activeTextStrokeEnabled = false
    var activeMagnifierShape: MagnifierShape = .circle
    var activeMagnifierFactor: CGFloat = 2.0
    var activeMagnifierConnectorEnabled = true
    var activeExportStyle: ExportStyle = .none
    var aspectRatio: SelectionAspectRatio = .free
    var sizeUnit: SizeDisplayUnit = .px
    var isCleanedUp = false
    var opacityScrollBaseline: [AnnotationItem]?
    var opacityScrollCommitWorkItem: DispatchWorkItem?
    var selectedAnnotationID: UUID? {
        didSet { syncToolbarSelectionState() }
    }

    let effectPatchCache = EffectPatchCache()
    var activeFontSize: CGFloat = 18
    var activeTextField: NSTextField?
    var exactSizeEditorView: NSView?
    var exactSizeWidthField: NSTextField?
    var exactSizeHeightField: NSTextField?
    var inlineConfirmBar: InlineConfirmBar?
    var activeTextOrigin: CGPoint?
    var editingAnnotationID: UUID?
    var savedTextEditColor: SRGBColor?
    var savedTextEditFontSize: CGFloat?

    let toolbarView = ToolbarView(frame: .zero)
    let magnifierView: MagnifierView
    let preferencesStore: CapturePreferencesStore?
    let historyStore: CaptureHistoryStore?
    let multiScreenLayout: MultiScreenLayout?
    var replayState: CaptureHistoryReplayState?
    var onSceneNeedsSync: (() -> Void)?
    var overlayHostProvider: ((CGPoint) -> SelectionOverlayHost?)?
    var onMultiScreenMagnifierSync: ((CGPoint) -> (offsetX: Int, offsetY: Int)?)?
    var toolbarHostOriginInPrimaryLocal: CGPoint = .zero
    var isMagnifierEnabled: Bool
    var lastMagnifierCursorPoint: CGPoint?
    var magnifierPixelOffsetX = 0
    var magnifierPixelOffsetY = 0

    var windowCandidates: [CGRect] = []
    var hoveredSnapRect: CGRect?
    var mouseDownPoint: CGPoint?
    var didDragSinceMouseDown = false

    var annotations: [AnnotationItem] { history.annotations }
    var selectedAnnotation: AnnotationItem? {
        guard let selectedAnnotationID else { return nil }
        return history.annotations.first { $0.id == selectedAnnotationID }
    }

    var onCancel: (() -> Void)?
    var onConfirmCopy: (() -> Void)?
    var onPinSelection: (() -> Void)?
    var onSavePNG: (() -> Void)?
    var onQuickSave: (() -> Void)?
    var onOCR: (() -> Void)?
    var onBarcode: (() -> Void)?
    var onScrollCapture: (() -> Void)?
    var onPickColor: ((String) -> Void)?

    init(
        image: CGImage,
        screenSize: CGSize,
        magnifierEnabled: Bool = true,
        windowCandidates: [CGRect] = [],
        preferencesStore: CapturePreferencesStore? = nil,
        historyStore: CaptureHistoryStore? = nil,
        multiScreenLayout: MultiScreenLayout? = nil
    ) {
        sourceImage = image
        imagePixelSize = CGSize(width: image.width, height: image.height)
        self.screenSize = screenSize
        backgroundImage = NSImage(cgImage: image, size: screenSize)
        isMagnifierEnabled = magnifierEnabled
        self.windowCandidates = windowCandidates
        self.preferencesStore = preferencesStore
        self.historyStore = historyStore
        self.multiScreenLayout = multiScreenLayout
        magnifierView = MagnifierView(image: image, screenSize: screenSize)
        super.init(frame: CGRect(origin: .zero, size: screenSize))
        setupSubviews()
        loadInitialPreferences()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    var pixelCropSize: CGSize {
        guard let selectionRect else { return .zero }
        if let replay = replayState {
            let relative = CGRect(
                x: selectionRect.minX - replay.baseRect.minX,
                y: selectionRect.minY - replay.baseRect.minY,
                width: selectionRect.width,
                height: selectionRect.height
            )
            return CoordinateConverter.pixelCropRect(
                forLocalAppKit: relative,
                screenSize: replay.baseRect.size,
                imagePixelSize: CGSize(
                    width: replay.entry.croppedBaseImage.width,
                    height: replay.entry.croppedBaseImage.height
                )
            ).size
        }
        if let layout = multiScreenLayout {
            return layout.pixelDimensions(forGlobalRect: layout.globalRect(fromPrimaryLocal: selectionRect))
        }
        return CoordinateConverter.pixelCropRect(
            forLocalAppKit: selectionRect,
            screenSize: screenSize,
            imagePixelSize: imagePixelSize
        ).size
    }

    var hasValidSelection: Bool {
        guard selectionRect != nil else { return false }
        let size = pixelCropSize
        return size.width >= 2 && size.height >= 2
    }

    var isEditingText: Bool { activeTextField != nil }

    private func setupSubviews() {
        setupToolbarBindings()
    }

    func showHint(_ text: String, duration: TimeInterval? = 1.6) {
        hintGeneration += 1
        let currentGeneration = hintGeneration
        hintText = text
        needsDisplay = true
        guard let duration else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, hintGeneration == currentGeneration else { return }
            hintText = nil
            needsDisplay = true
        }
    }

    func performUndo() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, history.undo() else { return }
        if let id = selectedAnnotationID, !history.annotations.contains(where: { $0.id == id }) {
            selectedAnnotationID = nil
        }
        syncToolbarHistoryState()
        needsDisplay = true
    }

    func performRedo() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, history.redo() else { return }
        if let id = selectedAnnotationID, !history.annotations.contains(where: { $0.id == id }) {
            selectedAnnotationID = nil
        }
        syncToolbarHistoryState()
        needsDisplay = true
    }

    func deleteSelectedAnnotation() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, let id = selectedAnnotationID else { return }
        if history.remove(id: id) {
            selectedAnnotationID = nil
            syncToolbarHistoryState()
            needsDisplay = true
        }
    }

    func beginNewSelection(at point: CGPoint) {
        if isReplayingHistory, !interactionBounds.contains(point) {
            showHint("历史回放仅支持在裁剪区域内编辑", duration: 1.2)
            return
        }
        dragMode = .newSelection(start: point)
        toolbarView.isHidden = true
        if hoveredSnapRect == nil { selectionRect = .zero }
        updateCursor(for: point)
        needsDisplay = true
    }

    func cancelActiveText() {
        if let savedColor = savedTextEditColor {
            activeColor = savedColor
        }
        if let savedSize = savedTextEditFontSize {
            activeFontSize = savedSize
        }
        removeActiveTextField()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func commitPendingOpacityChangeIfNeeded() {
        opacityScrollCommitWorkItem?.cancel()
        opacityScrollCommitWorkItem = nil
        guard let baseline = opacityScrollBaseline else { return }
        opacityScrollBaseline = nil
        history.commitChange(previousAnnotations: baseline)
        syncToolbarHistoryState()
    }

    func detachColorPanelIfOwned() {
        guard ToolbarView.activeColorPanelOwner === toolbarView else { return }
        ToolbarView.activeColorPanelOwner = nil
        let savedLevel = ToolbarView.savedColorPanelLevel
        let savedBehavior = ToolbarView.savedColorPanelCollectionBehavior
        ToolbarView.savedColorPanelLevel = nil
        ToolbarView.savedColorPanelCollectionBehavior = nil
        guard NSColorPanel.sharedColorPanelExists else { return }
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        if let savedLevel { panel.level = savedLevel }
        if let savedBehavior { panel.collectionBehavior = savedBehavior }
        panel.orderOut(nil)
    }

    func cleanup() {
        isCleanedUp = true
        commitPendingOpacityChangeIfNeeded()
        removeExactSizeEditor()
        removeInlineConfirmation()
        removeActiveTextField()
        selectedAnnotationID = nil
        history.reset()
        hoveredSnapRect = nil
        detachColorPanelIfOwned()
    }

    func updateHoveredSnap(at point: CGPoint) {
        guard !isReplayingHistory, selectionRect == nil, !windowCandidates.isEmpty else {
            if hoveredSnapRect != nil {
                hoveredSnapRect = nil
                needsDisplay = true
            }
            return
        }
        let candidate = WindowSnappingService.hitTestCandidate(at: point, in: windowCandidates)
        if candidate != hoveredSnapRect {
            hoveredSnapRect = candidate
            needsDisplay = true
        }
    }

    func removeActiveTextField() {
        activeTextField?.delegate = nil
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        activeTextOrigin = nil
        editingAnnotationID = nil
        savedTextEditColor = nil
        savedTextEditFontSize = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        drawScene(in: context)
        onSceneNeedsSync?()
    }
}

extension SelectionView {
    func notifySceneSync() {
        needsDisplay = true
        onSceneNeedsSync?()
    }

    func overlayHost(forPrimaryLocalPoint point: CGPoint) -> SelectionOverlayHost {
        overlayHostProvider?(point) ?? SelectionOverlayHost(view: self, originInPrimaryLocal: .zero, bounds: bounds)
    }

    func isPointOverToolbar(_ primaryLocalPoint: CGPoint) -> Bool {
        guard !toolbarView.isHidden else { return false }
        let local = CGPoint(
            x: primaryLocalPoint.x - toolbarHostOriginInPrimaryLocal.x,
            y: primaryLocalPoint.y - toolbarHostOriginInPrimaryLocal.y
        )
        return toolbarView.frame.contains(local)
    }

    func pointInOverlayView(_ primaryLocalPoint: CGPoint, view: NSView) -> CGPoint {
        guard view !== self, let viewWindow = view.window else { return primaryLocalPoint }
        let primaryOrigin = window?.frame.origin ?? multiScreenLayout?.primaryFrame.origin ?? .zero
        let global = CGPoint(x: primaryLocalPoint.x + primaryOrigin.x, y: primaryLocalPoint.y + primaryOrigin.y)
        let windowPoint = CGPoint(x: global.x - viewWindow.frame.minX, y: global.y - viewWindow.frame.minY)
        return view.convert(windowPoint, from: nil)
    }
}
