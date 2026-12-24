import AppKit

@MainActor
final class SelectionView: NSView, NSTextFieldDelegate {
    enum DragMode {
        case newSelection(start: CGPoint)
        case move(startMouse: CGPoint, originalRect: CGRect)
        case resize(handle: SelectionHandle, originalRect: CGRect)
        case drawAnnotation(tool: AnnotationTool, start: CGPoint, current: CGPoint, points: [CGPoint])
    }

    let sourceImage: CGImage
    let backgroundImage: NSImage
    let imagePixelSize: CGSize
    let screenSize: CGSize

    var selectionRect: CGRect?
    var dragMode: DragMode?
    private var hintText: String?
    private var hintGeneration = 0

    // 标注状态（绑定原始截图局部 AppKit point 坐标系）
    var history = AnnotationHistory()
    var activeTool: AnnotationTool = .select
    var activeColor: SRGBColor = .red
    var activeLineWidth: CGFloat = 4
    private let effectPatchCache = EffectPatchCache()
    private var activeFontSize: CGFloat = 18
    var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint?

    let toolbarView = ToolbarView(frame: .zero)
    let magnifierView: MagnifierView
    var isMagnifierEnabled: Bool

    var windowCandidates: [CGRect] = []
    var hoveredSnapRect: CGRect?
    var mouseDownPoint: CGPoint?
    var didDragSinceMouseDown = false

    var annotations: [AnnotationItem] { history.annotations }

    var onCancel: (() -> Void)?
    var onConfirmCopy: (() -> Void)?
    var onPinSelection: (() -> Void)?
    var onSavePNG: (() -> Void)?
    var onOCR: (() -> Void)?
    var onPickColor: ((String) -> Void)?

    init(
        image: CGImage,
        screenSize: CGSize,
        magnifierEnabled: Bool = true,
        windowCandidates: [CGRect] = []
    ) {
        sourceImage = image
        imagePixelSize = CGSize(width: image.width, height: image.height)
        self.screenSize = screenSize
        backgroundImage = NSImage(cgImage: image, size: screenSize)
        isMagnifierEnabled = magnifierEnabled
        self.windowCandidates = windowCandidates
        magnifierView = MagnifierView(image: image, screenSize: screenSize)
        super.init(frame: CGRect(origin: .zero, size: screenSize))
        setupSubviews()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    var pixelCropSize: CGSize {
        guard let selectionRect else { return .zero }
        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: selectionRect,
            screenSize: screenSize,
            imagePixelSize: imagePixelSize
        )
        return crop.size
    }

    var hasValidSelection: Bool {
        guard selectionRect != nil else { return false }
        let size = pixelCropSize
        return size.width >= 2 && size.height >= 2
    }

    var isEditingText: Bool { activeTextField != nil }

    private func setupSubviews() {
        toolbarView.isHidden = true
        toolbarView.onSelectTool = { [weak self] tool in
            guard let self else { return }
            commitActiveTextIfNeeded()
            activeTool = tool
            layoutToolbar()
            needsDisplay = true
        }
        toolbarView.onSelectColor = { [weak self] color in
            self?.activeColor = color
            self?.activeTextField?.textColor = color.nsColor
        }
        toolbarView.onSelectLineWidth = { [weak self] width in self?.activeLineWidth = width }
        toolbarView.onSelectFontSize = { [weak self] fontSize in
            self?.activeFontSize = fontSize
            self?.activeTextField?.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        }
        toolbarView.onUndo = { [weak self] in self?.performUndo() }
        toolbarView.onRedo = { [weak self] in self?.performRedo() }
        toolbarView.onOCR = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onOCR?()
        }
        toolbarView.onSavePNG = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onSavePNG?()
        }
        toolbarView.onPin = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onPinSelection?()
        }
        toolbarView.onCancel = { [weak self] in self?.onCancel?() }
        toolbarView.onConfirmCopy = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onConfirmCopy?()
        }
        addSubview(toolbarView)
        addSubview(magnifierView)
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
        guard activeTextField == nil, history.undo() else { return }
        syncToolbarHistoryState()
        needsDisplay = true
    }

    func performRedo() {
        guard activeTextField == nil, history.redo() else { return }
        syncToolbarHistoryState()
        needsDisplay = true
    }

    func beginNewSelection(at point: CGPoint) {
        dragMode = .newSelection(start: point)
        toolbarView.isHidden = true
        if hoveredSnapRect == nil { selectionRect = .zero }
        updateCursor(for: point)
        needsDisplay = true
    }

    func beginTextInput(at point: CGPoint) {
        removeActiveTextField()
        let fieldWidth = min(max(bounds.maxX - point.x - 16, 120), 320)
        let fieldHeight = max(activeFontSize + 12, 28)
        let rect = CGRect(x: point.x, y: point.y - fieldHeight / 2, width: fieldWidth, height: fieldHeight)
        let field = NSTextField(frame: rect)
        field.font = NSFont.systemFont(ofSize: activeFontSize, weight: .semibold)
        field.textColor = activeColor.nsColor
        field.backgroundColor = NSColor(white: 0.1, alpha: 0.65)
        field.isBordered = true
        field.focusRingType = .none
        field.placeholderString = "输入文字，Enter 提交"
        field.delegate = self
        addSubview(field)
        activeTextField = field
        activeTextOrigin = CGPoint(x: point.x, y: point.y - activeFontSize / 2)
        magnifierView.isHidden = true
        window?.makeFirstResponder(field)
    }

    func commitActiveTextIfNeeded() {
        guard let field = activeTextField, let origin = activeTextOrigin else { return }
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
            editor.unmarkText()
        }
        let rawText = field.currentEditor()?.string ?? field.stringValue
        field.validateEditing()
        window?.makeFirstResponder(self)
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        removeActiveTextField()
        if !trimmed.isEmpty {
            history.append(AnnotationItem(
                kind: .text(origin: origin, content: trimmed, fontSize: activeFontSize),
                color: activeColor,
                lineWidth: activeLineWidth
            ))
            syncToolbarHistoryState()
        }
        needsDisplay = true
    }

    func cancelActiveText() {
        removeActiveTextField()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func cleanup() {
        removeActiveTextField()
        history.reset()
        hoveredSnapRect = nil
    }

    func updateHoveredSnap(at point: CGPoint) {
        guard selectionRect == nil, !windowCandidates.isEmpty else {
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

    private func removeActiveTextField() {
        activeTextField?.delegate = nil
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        activeTextOrigin = nil
    }

    func syncToolbarHistoryState() {
        toolbarView.canUndo = history.canUndo
        toolbarView.canRedo = history.canRedo
    }

    func layoutToolbar() {
        guard let selection = selectionRect, hasValidSelection, dragMode == nil else {
            toolbarView.isHidden = true
            return
        }
        toolbarView.layoutSubtreeIfNeeded()
        toolbarView.frame = ToolbarView.preferredFrame(
            toolbarSize: toolbarView.fittingSize,
            forSelection: selection,
            in: bounds
        )
        toolbarView.isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }

        backgroundImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)

        var previewAnnotations = history.annotations
        if case let .drawAnnotation(tool, start, current, points) = dragMode, let draft = makeAnnotationItem(
            tool: tool,
            start: start,
            end: current,
            points: points
        ) {
            previewAnnotations.append(draft)
        }
        AnnotationRenderer.drawAnnotationsForPreview(
            previewAnnotations,
            in: context,
            baseImage: sourceImage,
            screenSize: screenSize,
            patchCache: effectPatchCache
        )

        if let selection = selectionRect, selection.width > 0, selection.height > 0 {
            let maskPath = NSBezierPath()
            maskPath.appendRect(bounds)
            maskPath.appendRect(selection)
            maskPath.windingRule = .evenOdd
            NSColor(white: 0, alpha: 0.45).setFill()
            maskPath.fill()

            let border = NSBezierPath(rect: selection)
            border.lineWidth = 1
            NSColor.white.setStroke()
            border.stroke()
            drawHandles(in: selection)
            drawSizeLabel(for: selection)
        } else {
            NSColor(white: 0, alpha: 0.45).setFill()
            NSBezierPath(rect: bounds).fill()
            if let snap = hoveredSnapRect {
                let highlight = NSBezierPath(rect: snap)
                NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
                highlight.fill()
                NSColor.controlAccentColor.setStroke()
                highlight.lineWidth = 2
                highlight.stroke()
            }
        }
        if let hintText {
            drawHintBanner(hintText)
        }
    }

    func control(_: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() {
            return false
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelActiveText()
            return true
        }
        return false
    }
}
