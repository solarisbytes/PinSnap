import AppKit
import Carbon.HIToolbox

@MainActor
final class RecordingRegionOverlayView: NSView {
    enum DragMode {
        case newSelection(start: CGPoint, previous: CGRect?)
        case move(start: CGPoint, original: CGRect)
        case resize(handle: SelectionHandle, original: CGRect)
    }

    private static let dragThreshold: CGFloat = 3

    let screen: RecordingSelectionScreen
    let hintText: String
    let toolbar = RecordingSelectionToolbarView(frame: .zero)

    private(set) var selectionRect: CGRect?
    private var dragMode: DragMode?
    var hoveredSnapRect: CGRect?
    private var didDrag = false
    private var trackingArea: NSTrackingArea?

    var onConfirm: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    init(screen: RecordingSelectionScreen, hintText: String) {
        self.screen = screen
        self.hintText = hintText
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        toolbar.isHidden = true
        toolbar.onStart = { [weak self] in self?.confirmSelection() }
        toolbar.onCancel = { [weak self] in self?.onCancel?() }
        addSubview(toolbar)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawScene()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        handleMouseDown(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        handleMouseDragged(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        handleMouseUp(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateCursor(at: point)
        updateHoveredSnap(at: point)
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    override func rightMouseDown(with _: NSEvent) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    func handleMouseDown(at rawPoint: CGPoint) {
        let point = SelectionGeometry.clamp(point: rawPoint, to: bounds)
        if !toolbar.isHidden, toolbar.frame.contains(point) {
            dragMode = nil
            didDrag = false
            hoveredSnapRect = nil
            return
        }
        didDrag = false
        hoveredSnapRect = nil
        if let current = selectionRect, isValidSelection(current) {
            if let handle = SelectionGeometry.hitTestHandle(at: point, in: current) {
                dragMode = .resize(handle: handle, original: current)
                return
            }
            if current.contains(point) {
                dragMode = .move(start: point, original: current)
                return
            }
            dragMode = .newSelection(start: point, previous: current)
            needsDisplay = true
            return
        }
        dragMode = .newSelection(start: point, previous: nil)
        needsDisplay = true
    }

    func handleMouseDragged(to rawPoint: CGPoint) {
        guard let mode = dragMode else { return }
        let clamped = SelectionGeometry.clamp(point: rawPoint, to: bounds)
        beginDragIfNeeded(from: dragStartPoint(for: mode), to: clamped)
        guard didDrag else { return }
        switch mode {
        case let .newSelection(start, _):
            selectionRect = SelectionGeometry.makeRect(from: start, to: clamped, in: bounds)
        case let .move(start, original):
            let origin = CGPoint(
                x: original.minX + (clamped.x - start.x),
                y: original.minY + (clamped.y - start.y)
            )
            selectionRect = SelectionGeometry.move(rect: original, proposedOrigin: origin, in: bounds)
        case let .resize(handle, original):
            selectionRect = SelectionGeometry.resize(
                rect: original,
                handle: handle,
                to: clamped,
                in: bounds,
                minSize: minimumSelectionPointSize
            )
        }
        needsDisplay = true
    }

    func handleMouseUp(at rawPoint: CGPoint) {
        guard let mode = dragMode else { return }
        let clamped = SelectionGeometry.clamp(point: rawPoint, to: bounds)
        let wasDrag = didDrag || exceedsDragThreshold(from: dragStartPoint(for: mode), to: clamped)
        switch mode {
        case let .newSelection(start, previous):
            if wasDrag {
                let candidate = SelectionGeometry.makeRect(from: start, to: clamped, in: bounds)
                selectionRect = isValidSelection(candidate) ? candidate : previous
            } else {
                let snap = hoveredSnapRect
                    ?? WindowSnappingService.hitTestCandidate(at: clamped, in: screen.snapCandidates)
                selectionRect = if let snap, isValidSelection(snap) { snap } else { previous }
            }
        case let .move(_, original), let .resize(_, original):
            if !wasDrag { selectionRect = original }
        }
        dragMode = nil
        didDrag = false
        hoveredSnapRect = nil
        layoutToolbar()
        updateCursor(at: clamped)
        needsDisplay = true
    }

    func confirmSelection() {
        guard let selection = selectionRect, isValidSelection(selection) else { return }
        onConfirm?(selection)
    }

    func updateHoveredSnap(at rawPoint: CGPoint) {
        guard dragMode == nil, selectionRect == nil else {
            if hoveredSnapRect != nil {
                hoveredSnapRect = nil
                needsDisplay = true
            }
            return
        }
        let point = SelectionGeometry.clamp(point: rawPoint, to: bounds)
        let candidate = WindowSnappingService.hitTestCandidate(at: point, in: screen.snapCandidates)
        if candidate != hoveredSnapRect {
            hoveredSnapRect = candidate
            needsDisplay = true
        }
    }

    func isValidSelection(_ rect: CGRect) -> Bool {
        screen.isValidSelection(rect.standardized)
    }

    private var minimumSelectionPointSize: CGSize {
        let scaleX = screen.pixelSize.width / max(bounds.width, 1)
        let scaleY = screen.pixelSize.height / max(bounds.height, 1)
        return CGSize(width: 2 / max(scaleX, 0.0001), height: 2 / max(scaleY, 0.0001))
    }

    private func selectionAnchor(for handle: SelectionHandle, in rect: CGRect) -> CGPoint {
        let centers = SelectionGeometry.handleCenters(for: rect)
        return centers[handle] ?? CGPoint(x: rect.midX, y: rect.midY)
    }

    private func dragStartPoint(for mode: DragMode) -> CGPoint {
        switch mode {
        case let .newSelection(start, _), let .move(start, _):
            start
        case let .resize(handle, original):
            selectionAnchor(for: handle, in: original)
        }
    }

    private func exceedsDragThreshold(from start: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - start.x, point.y - start.y) >= Self.dragThreshold
    }

    private func beginDragIfNeeded(from start: CGPoint, to point: CGPoint) {
        guard !didDrag, exceedsDragThreshold(from: start, to: point) else { return }
        didDrag = true
        toolbar.isHidden = true
    }

    private func layoutToolbar() {
        guard let selection = selectionRect, isValidSelection(selection), dragMode == nil else {
            toolbar.isHidden = true
            return
        }
        let size = toolbar.fittingSize
        toolbar.frame = FloatingPlacement.frameBelowOrAbove(
            size: size,
            anchor: selection,
            in: bounds,
            gap: 10,
            margin: 8,
            alignment: .center,
            preferBelow: true,
            clampsSize: true
        )
        toolbar.layoutSubtreeIfNeeded()
        toolbar.isHidden = false
    }

    private func updateCursor(at point: CGPoint) {
        if let dragMode {
            switch dragMode {
            case .move:
                NSCursor.closedHand.set()
            case let .resize(handle, _):
                RecordingSelectionCursor.resizeCursor(for: handle).set()
            case .newSelection:
                NSCursor.crosshair.set()
            }
            return
        }
        RecordingSelectionCursor.cursor(
            at: point,
            selection: selectionRect,
            toolbarFrame: toolbar.isHidden ? nil : toolbar.frame
        ).set()
    }
}
