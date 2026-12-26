import AppKit

/// Pin re-annotation canvas (all vector annotations live in logical pixel space; drawing and export align exactly).
@MainActor
final class PinAnnotationCanvasView: NSView, NSTextFieldDelegate {
    enum DragMode {
        case drawAnnotation(
            tool: AnnotationTool,
            start: CGPoint,
            current: CGPoint,
            points: [CGPoint],
            isShiftPressed: Bool
        )
        case eraseAnnotations(baseline: [AnnotationItem], lastPoint: CGPoint)
        case moveAnnotation(id: UUID, startPoint: CGPoint, original: AnnotationItem, baseline: [AnnotationItem])
        case resizeAnnotation(
            id: UUID,
            handle: AnnotationControlHandle,
            original: AnnotationItem,
            baseline: [AnnotationItem]
        )
    }

    let baseImage: CGImage
    let logicalSize: CGSize
    let preferencesStore: CapturePreferencesStore?
    let toolbarView: ToolbarView
    let effectPatchCache = EffectPatchCache()

    var history = AnnotationHistory()
    var dragMode: DragMode?
    var annotationState = AnnotationToolState(tool: .arrow)

    var selectedAnnotationID: UUID? {
        didSet { syncToolbarSelectionState() }
    }

    var activeTextField: NSTextField?
    var activeTextOrigin: CGPoint?
    var editingAnnotationID: UUID?
    var savedTextEditColor: SRGBColor?
    var savedTextEditFontSize: CGFloat?
    var opacityScrollBaseline: [AnnotationItem]?
    var opacityScrollCommitWorkItem: DispatchWorkItem?

    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?
    var onToolbarSizeDidChange: (() -> Void)?

    var annotations: [AnnotationItem] { history.annotations }
    var logicalBounds: CGRect { CGRect(origin: .zero, size: logicalSize) }

    init(
        baseImage: CGImage,
        logicalSize: CGSize,
        toolbarView: ToolbarView,
        preferencesStore: CapturePreferencesStore? = nil
    ) {
        self.baseImage = baseImage
        self.logicalSize = CGSize(width: max(1, logicalSize.width), height: max(1, logicalSize.height))
        self.toolbarView = toolbarView
        self.preferencesStore = preferencesStore
        super.init(frame: CGRect(origin: .zero, size: self.logicalSize))
        loadPreferences()
        bindToolbar()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    func logicalPoint(from event: NSEvent) -> CGPoint {
        let viewPoint = convert(event.locationInWindow, from: nil)
        return PinAnnotationGeometry.viewToLogical(viewPoint, viewSize: bounds.size, logicalSize: logicalSize)
    }

    func bakedImage() -> CGImage? {
        commitActiveTextIfNeeded()
        commitPendingOpacityChangeIfNeeded()
        return PinAnnotationGeometry.bakeAnnotatedImage(
            baseImage: baseImage,
            logicalSize: logicalSize,
            annotations: history.annotations
        )
    }

    func cleanup() {
        commitPendingOpacityChangeIfNeeded()
        removeActiveTextField()
        toolbarView.cleanup()
        detachColorPanelIfOwned()
        selectedAnnotationID = nil
        history.reset()
    }

    func detachColorPanelIfOwned() {
        SharedColorPanelCoordinator.shared.dismissIfOwned(by: toolbarView)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext,
              logicalSize.width > 0, logicalSize.height > 0
        else { return }
        context.saveGState()
        defer { context.restoreGState() }

        let scaleX = bounds.width / logicalSize.width
        let scaleY = bounds.height / logicalSize.height
        context.scaleBy(x: scaleX, y: scaleY)
        context.interpolationQuality = .high
        context.draw(baseImage, in: logicalBounds)

        var items = history.annotations
        if case let .drawAnnotation(tool, start, current, points, isShift) = dragMode, let preview = makeAnnotationItem(
            tool: tool,
            start: start,
            end: current,
            points: points,
            isShiftPressed: isShift
        ) {
            items.append(preview)
        }
        AnnotationRenderer.drawAnnotationsForPreview(
            items,
            in: context,
            baseImage: baseImage,
            screenSize: logicalSize,
            patchCache: effectPatchCache
        )
        if let selected = selectedAnnotation, dragMode == nil {
            AnnotationEditing.drawSelectionOverlay(for: selected)
        }
    }

    func syncToolbarSelectionState() {
        guard let item = selectedAnnotation else {
            toolbarView.inspectedAnnotationTool = nil
            syncSessionToolbarFromActiveState()
            onToolbarSizeDidChange?()
            return
        }
        let tool = AnnotationEditing.tool(for: item)
        toolbarView.inspectedAnnotationTool = tool
        sessionApplyItemStyleToToolbar(item, tool: tool)
        onToolbarSizeDidChange?()
    }
}
