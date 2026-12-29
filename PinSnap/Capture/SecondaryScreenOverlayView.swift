import AppKit

/// Secondary-screen overlay view: renders this screen's image with the cross-screen synchronized selection cutout, and
/// maps mouse/keyboard events uniformly into the primary `SelectionView` coordinate system.
@MainActor
final class SecondaryScreenOverlayView: NSView {
    let tile: DisplayCaptureTile
    let backgroundImage: NSImage
    let primaryFrame: CGRect
    let magnifierView: MagnifierView
    private let effectPatchCache = EffectPatchCache()
    weak var primarySelectionView: SelectionView?

    init(tile: DisplayCaptureTile, primaryFrame: CGRect, primarySelectionView: SelectionView) {
        self.tile = tile
        self.primaryFrame = primaryFrame
        self.primarySelectionView = primarySelectionView
        backgroundImage = NSImage(cgImage: tile.image, size: tile.frame.size)
        magnifierView = MagnifierView(image: tile.image, screenSize: tile.frame.size)
        super.init(frame: CGRect(origin: .zero, size: tile.frame.size))
        addSubview(magnifierView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    private func primaryLocalPoint(from event: NSEvent) -> CGPoint {
        let global: CGPoint = if let window {
            window.convertPoint(toScreen: event.locationInWindow)
        } else {
            NSEvent.mouseLocation
        }
        return CGPoint(x: global.x - primaryFrame.minX, y: global.y - primaryFrame.minY)
    }

    private var translationToTileLocal: CGPoint {
        CGPoint(x: primaryFrame.minX - tile.frame.minX, y: primaryFrame.minY - tile.frame.minY)
    }

    private func toTileLocal(_ primaryLocal: CGPoint) -> CGPoint {
        CGPoint(x: primaryLocal.x + translationToTileLocal.x, y: primaryLocal.y + translationToTileLocal.y)
    }

    @discardableResult
    func updateMagnifier(forPrimaryLocal point: CGPoint) -> (offsetX: Int, offsetY: Int)? {
        let tileLocal = toTileLocal(point)
        guard bounds.contains(tileLocal),
              let primary = primarySelectionView,
              primary.isMagnifierEnabled,
              primary.activeTextField == nil,
              !primary.isInlineBarActive,
              primary.dragMode == nil,
              !primary.isPointOverToolbar(point)
        else {
            magnifierView.isHidden = true
            return nil
        }
        magnifierView.colorFormat = primary.activeColorFormat
        magnifierView.canNudgePixel = primary.selectionRect == nil
        let clamped = magnifierView.update(
            forLocalPoint: tileLocal,
            pixelOffset: (primary.magnifierPixelOffsetX, primary.magnifierPixelOffsetY),
            in: bounds
        )
        return (offsetX: clamped.offsetX, offsetY: clamped.offsetY)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        backgroundImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)

        guard let primary = primarySelectionView else {
            drawDimMask(selectionInThisTile: nil)
            return
        }
        let offset = translationToTileLocal
        let previewAnnotations = primary.currentPreviewAnnotations().map {
            AnnotationEditing.translated($0, by: offset)
        }
        if !previewAnnotations.isEmpty {
            AnnotationRenderer.drawAnnotationsForPreview(
                previewAnnotations,
                in: context,
                baseImage: tile.image,
                screenSize: tile.frame.size,
                patchCache: effectPatchCache
            )
        }
        let localSelection = primary.selectionRect.map {
            $0.offsetBy(dx: offset.x, dy: offset.y)
        }
        if primary.isContentZoomed, let localSelection, let patch = primary.contentPatchImage() {
            context.saveGState()
            context.clip(to: localSelection)
            context.interpolationQuality = .high
            patch.draw(in: localSelection, from: .zero, operation: .sourceOver, fraction: 1)
            context.restoreGState()
        }
        drawDimMask(selectionInThisTile: localSelection)
    }

    private func drawDimMask(selectionInThisTile selection: CGRect?) {
        let maskPath = NSBezierPath()
        maskPath.appendRect(bounds)
        if let selection, selection.intersects(bounds), selection.width > 0, selection.height > 0 {
            let clipped = selection.intersection(bounds)
            maskPath.appendRect(clipped)
            maskPath.windingRule = .evenOdd
            NSColor(white: 0, alpha: 0.45).setFill()
            maskPath.fill()

            let border = NSBezierPath(rect: selection)
            border.lineWidth = 1
            NSColor.white.setStroke()
            border.stroke()
            return
        }
        NSColor(white: 0, alpha: 0.45).setFill()
        maskPath.fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard let primary = primarySelectionView else { return }
        primary.window?.makeKeyAndOrderFront(nil)
        let point = primaryLocalPoint(from: event)
        primary.lastMagnifierCursorPoint = point
        primary.handleExternalMouseDown(
            atPrimaryLocal: point,
            clickCount: event.clickCount,
            isShiftPressed: event.modifierFlags.contains(.shift)
        )
        primary.notifySceneSync()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let primary = primarySelectionView else { return }
        primary.handleExternalDrag(
            toPrimaryLocal: primaryLocalPoint(from: event),
            isShiftPressed: event.modifierFlags.contains(.shift)
        )
    }

    override func mouseUp(with event: NSEvent) {
        guard let primary = primarySelectionView else { return }
        primary.handleExternalMouseUp(atPrimaryLocal: primaryLocalPoint(from: event))
    }

    override func mouseMoved(with event: NSEvent) {
        guard let primary = primarySelectionView else { return }
        let point = primaryLocalPoint(from: event)
        if let prev = primary.lastMagnifierCursorPoint, hypot(point.x - prev.x, point.y - prev.y) > 0.01 {
            primary.magnifierPixelOffsetX = 0
            primary.magnifierPixelOffsetY = 0
        }
        primary.lastMagnifierCursorPoint = point
        primary.updateCursor(for: point)
        let overToolbar = primary.isPointOverToolbar(point)
        if primary.canRefreshMagnifier, !overToolbar {
            primary.refreshMagnifier(at: point)
        } else {
            magnifierView.isHidden = true
            primary.magnifierView.isHidden = true
            _ = primary.onMultiScreenMagnifierSync?(point)
        }
        primary.updateHoveredSnap(at: point)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let primary = primarySelectionView else { return }
        if primary.handleContentZoomScroll(with: event, atPrimaryLocal: primaryLocalPoint(from: event)) {
            return
        }
        primary.scrollWheel(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        primarySelectionView?.rightMouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        primarySelectionView?.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        primarySelectionView?.performKeyEquivalent(with: event) ?? super.performKeyEquivalent(with: event)
    }
}
