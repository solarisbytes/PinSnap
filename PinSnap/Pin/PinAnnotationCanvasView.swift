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

    var activeTool: AnnotationTool {
        get { annotationState.tool }
        set { annotationState.tool = newValue }
    }

    var activeColor: SRGBColor {
        get { annotationState.color }
        set { annotationState.color = newValue }
    }

    var activeLineWidth: CGFloat {
        get { annotationState.lineWidth }
        set { annotationState.lineWidth = newValue }
    }

    var activeFontSize: CGFloat {
        get { annotationState.fontSize }
        set { annotationState.fontSize = newValue }
    }

    var activeOpacity: CGFloat {
        get { annotationState.opacity }
        set { annotationState.opacity = newValue }
    }

    var activeHighlighterOpacity: CGFloat {
        get { annotationState.highlighterOpacity }
        set { annotationState.highlighterOpacity = newValue }
    }

    var activeLineStyle: AnnotationLineStyle {
        get { annotationState.lineStyle }
        set { annotationState.lineStyle = newValue }
    }

    var activeArrowStyle: AnnotationArrowStyle {
        get { annotationState.arrowStyle }
        set { annotationState.arrowStyle = newValue }
    }

    var activeShapeFilled: Bool {
        get { annotationState.shapeFilled }
        set { annotationState.shapeFilled = newValue }
    }

    var activeTextBackgroundEnabled: Bool {
        get { annotationState.textBackgroundEnabled }
        set { annotationState.textBackgroundEnabled = newValue }
    }

    var activeTextStrokeEnabled: Bool {
        get { annotationState.textStrokeEnabled }
        set { annotationState.textStrokeEnabled = newValue }
    }

    var activeMagnifierShape: MagnifierShape {
        get { annotationState.magnifierShape }
        set { annotationState.magnifierShape = newValue }
    }

    var activeMagnifierFactor: CGFloat {
        get { annotationState.magnifierFactor }
        set { annotationState.magnifierFactor = newValue }
    }

    var activeMagnifierConnectorEnabled: Bool {
        get { annotationState.magnifierConnectorEnabled }
        set { annotationState.magnifierConnectorEnabled = newValue }
    }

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
    var isEditingText: Bool { activeTextField != nil }
    var selectedAnnotation: AnnotationItem? {
        guard let selectedAnnotationID else { return nil }
        return history.annotations.first { $0.id == selectedAnnotationID }
    }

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

    func performUndo() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, history.undo() else { return }
        if let id = selectedAnnotationID, !history.annotations.contains(where: { $0.id == id }) {
            selectedAnnotationID = nil
        }
        syncHistoryState()
        needsDisplay = true
    }

    func performRedo() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, history.redo() else { return }
        if let id = selectedAnnotationID, !history.annotations.contains(where: { $0.id == id }) {
            selectedAnnotationID = nil
        }
        syncHistoryState()
        needsDisplay = true
    }

    func deleteSelectedAnnotation() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, let id = selectedAnnotationID else { return }
        if history.remove(id: id) {
            selectedAnnotationID = nil
            syncHistoryState()
            needsDisplay = true
        }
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
            drawSelectionOverlay(for: selected)
        }
    }

    private func drawSelectionOverlay(for item: AnnotationItem) {
        AnnotationEditing.drawSelectionOverlay(for: item)
    }

    func syncHistoryState() {
        toolbarView.canUndo = history.canUndo
        toolbarView.canRedo = history.canRedo
    }

    func syncToolbarSelectionState() {
        guard let item = selectedAnnotation else {
            toolbarView.inspectedAnnotationTool = nil
            syncToolbarFromActiveState()
            onToolbarSizeDidChange?()
            return
        }
        let tool = AnnotationEditing.tool(for: item)
        toolbarView.inspectedAnnotationTool = tool
        if tool.usesColor { toolbarView.selectedColor = item.color }
        if tool.usesLineWidth { toolbarView.selectedLineWidth = item.lineWidth }
        if tool.usesLineStyle { toolbarView.selectedLineStyle = item.lineStyle }
        if tool.usesArrowStyle { toolbarView.selectedArrowStyle = item.arrowStyle }
        if tool.usesFillMode { toolbarView.isShapeFilled = item.isFilled }
        if tool.usesOpacity { toolbarView.selectedOpacity = item.opacity }
        if tool.usesTextStyle {
            toolbarView.isTextBackgroundEnabled = item.textStyle.backgroundColor != nil
            toolbarView.isTextStrokeEnabled = item.textStyle.strokeWidth > 0
        }
        if case let .text(_, _, fontSize) = item.kind { toolbarView.selectedFontSize = fontSize }
        if case let .magnifier(_, _, factor, shape, _, connector) = item.kind {
            toolbarView.selectedMagnifierFactor = factor
            toolbarView.selectedMagnifierShape = shape
            toolbarView.isMagnifierConnectorEnabled = connector
        }
        onToolbarSizeDidChange?()
    }

    func commitPendingOpacityChangeIfNeeded() {
        opacityScrollCommitWorkItem?.cancel()
        opacityScrollCommitWorkItem = nil
        guard let baseline = opacityScrollBaseline else { return }
        opacityScrollBaseline = nil
        history.commitChange(previousAnnotations: baseline)
        syncHistoryState()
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
}
