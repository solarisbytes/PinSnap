import AppKit

@MainActor
final class CaptureSession {
    enum FinishReason: Equatable {
        case copy
        case pin
        case cancel
        case colorPick(String)
        case ocrCopy
        case barcodeCopy
        case savePNG
        case scrollCapture
    }

    let screenFrame: CGRect
    let image: CGImage
    let overlayWindow: OverlayWindow
    let overlayWindows: [OverlayWindow]
    let secondaryViews: [SecondaryScreenOverlayView]
    let multiScreenLayout: MultiScreenLayout?
    let selectionView: SelectionView

    private(set) var isFinished = false
    var isSaveInProgress = false
    var onFinish: ((CaptureSession, FinishReason) -> Void)?
    var onRequestSavePNG: ((CaptureSession) -> Void)?
    var onRequestQuickSave: ((CaptureSession) -> Void)?
    var onRequestOCR: ((CaptureSession) -> Void)?
    var onRequestBarcode: ((CaptureSession) -> Void)?
    var onRequestScrollCapture: ((CaptureSession) -> Void)?

    init(
        screenFrame: CGRect,
        image: CGImage,
        magnifierEnabled: Bool = true,
        windowCandidates: [CGRect] = [],
        preferencesStore: CapturePreferencesStore? = nil,
        historyStore: CaptureHistoryStore? = nil
    ) {
        self.screenFrame = screenFrame
        self.image = image
        multiScreenLayout = nil
        let view = SelectionView(
            image: image,
            screenSize: screenFrame.size,
            magnifierEnabled: magnifierEnabled,
            windowCandidates: windowCandidates,
            preferencesStore: preferencesStore,
            historyStore: historyStore
        )
        selectionView = view
        let primaryWindow = OverlayWindow(screenFrame: screenFrame, contentView: view)
        overlayWindow = primaryWindow
        overlayWindows = [primaryWindow]
        secondaryViews = []
        bindSelectionViewCallbacks()
    }

    init(
        multiScreenLayout: MultiScreenLayout,
        magnifierEnabled: Bool = true,
        windowCandidates: [CGRect] = [],
        preferencesStore: CapturePreferencesStore? = nil,
        historyStore: CaptureHistoryStore? = nil
    ) {
        let primaryTile = multiScreenLayout.tiles.first { $0.displayID == multiScreenLayout.primaryDisplayID }
            ?? multiScreenLayout.tiles[0]
        screenFrame = primaryTile.frame
        image = primaryTile.image
        self.multiScreenLayout = multiScreenLayout
        let view = SelectionView(
            image: primaryTile.image,
            screenSize: primaryTile.frame.size,
            magnifierEnabled: magnifierEnabled,
            windowCandidates: windowCandidates,
            preferencesStore: preferencesStore,
            historyStore: historyStore,
            multiScreenLayout: multiScreenLayout
        )
        selectionView = view
        let primaryWindow = OverlayWindow(screenFrame: primaryTile.frame, contentView: view)
        var allWindows: [OverlayWindow] = [primaryWindow]
        var extras: [SecondaryScreenOverlayView] = []
        for tile in multiScreenLayout.tiles where tile.displayID != primaryTile.displayID {
            let secondary = SecondaryScreenOverlayView(
                tile: tile,
                primaryFrame: primaryTile.frame,
                primarySelectionView: view
            )
            let secondaryWindow = OverlayWindow(screenFrame: tile.frame, contentView: secondary)
            allWindows.append(secondaryWindow)
            extras.append(secondary)
        }
        overlayWindow = primaryWindow
        overlayWindows = allWindows
        secondaryViews = extras
        bindMultiScreenCallbacks(view: view)
        bindSelectionViewCallbacks()
    }

    func syncSecondaryOverlays() {
        for view in secondaryViews {
            view.needsDisplay = true
        }
    }

    private func bindSelectionViewCallbacks() {
        let view = selectionView
        view.onCancel = { [weak self] in self?.finish(reason: .cancel) }
        view.onConfirmCopy = { [weak self] in self?.finish(reason: .copy) }
        view.onPinSelection = { [weak self] in self?.finish(reason: .pin) }
        view.onPickColor = { [weak self] hex in self?.finish(reason: .colorPick(hex)) }
        view.onSavePNG = { [weak self] in self?.triggerSelectionAction { self?.onRequestSavePNG?($0) } }
        view.onQuickSave = { [weak self] in self?.triggerSelectionAction { self?.onRequestQuickSave?($0) } }
        view.onOCR = { [weak self] in self?.triggerSelectionAction { self?.onRequestOCR?($0) } }
        view.onBarcode = { [weak self] in self?.triggerSelectionAction { self?.onRequestBarcode?($0) } }
        view.onScrollCapture = { [weak self] in
            self?.handleScrollCaptureTrigger()
        }
    }

    func triggerSelectionAction(_ action: (CaptureSession) -> Void) {
        guard selectionView.hasValidSelection else {
            selectionView.showHint(L10n.tr("common.selectRegionFirst"))
            return
        }
        action(self)
    }

    func start(ordersFront: Bool = true) {
        if ordersFront {
            NSApp.activate(ignoringOtherApps: true)
            for window in overlayWindows where window !== overlayWindow {
                window.orderFront(nil)
            }
            overlayWindow.makeKeyAndOrderFront(nil)
        }
        let mouseLocation = NSEvent.mouseLocation
        let localPoint = CGPoint(
            x: mouseLocation.x - screenFrame.minX,
            y: mouseLocation.y - screenFrame.minY
        )
        selectionView.lastMagnifierCursorPoint = localPoint
        selectionView.updateHoveredSnap(at: localPoint)
        selectionView.updateCursor(for: localPoint)
        if ordersFront {
            overlayWindow.makeFirstResponder(selectionView)
        }
    }

    var coordinateContext: SelectionCoordinateContext {
        SelectionCoordinateContext(
            screenFrame: screenFrame,
            imagePixelSize: CGSize(width: image.width, height: image.height),
            replayState: selectionView.replayState,
            multiScreenLayout: multiScreenLayout
        )
    }

    func selectionGlobalRect() -> CGRect? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        let base = coordinateContext.globalRect(fromPrimaryLocal: local)
        let style = selectionView.activeExportStyle
        guard !style.isDefault else { return base }
        let pad = style.pointPadding()
        return CGRect(
            x: base.minX - pad.left,
            y: base.minY - pad.bottom,
            width: base.width + pad.left + pad.right,
            height: base.height + pad.top + pad.bottom
        )
    }

    func croppedImage() -> CGImage? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        if selectionView.isContentZoomed {
            return selectionView.renderContentCroppedImage()
        }
        let context = coordinateContext
        if let replay = context.replayState {
            let relativeAnnotations = selectionView.annotations.map {
                AnnotationEditing.translated($0, by: CGPoint(x: -replay.baseRect.minX, y: -replay.baseRect.minY))
            }
            return RenderEngine.render(
                image: replay.entry.croppedBaseImage,
                pixelRect: context.pixelCropRect(for: local),
                screenSize: replay.baseRect.size,
                annotations: relativeAnnotations,
                exportStyle: selectionView.activeExportStyle
            )
        }
        if let layout = context.multiScreenLayout {
            return MultiScreenStitcher.render(
                selectionGlobalRect: context.globalRect(fromPrimaryLocal: local),
                layout: layout,
                annotationsInPrimaryLocal: selectionView.annotations,
                exportStyle: selectionView.activeExportStyle
            )
        }
        return RenderEngine.render(
            image: image,
            pixelRect: context.pixelCropRect(for: local),
            screenSize: screenFrame.size,
            annotations: selectionView.annotations,
            exportStyle: selectionView.activeExportStyle
        )
    }

    /// Single exit point for all finish paths; idempotent, so repeated calls clean up only once.
    @discardableResult
    func finish(reason: FinishReason) -> Bool {
        guard !isFinished else { return false }
        // Block re-entry from old-session exports such as F3 during background saves, except explicit cancellation or
        // completion of this save.
        if isSaveInProgress, reason != .savePNG, reason != .cancel { return false }
        // If inline exact-size input has not been committed with Return, exporting via a global shortcut such as F3
        // must still apply a valid entered size.
        _ = selectionView.commitExactSizeInput()
        switch reason {
        case .copy, .pin, .scrollCapture:
            if !selectionView.hasValidSelection {
                selectionView.showHint(L10n.tr("common.selectRegionFirst"))
                return false
            }
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG:
            break
        }
        isFinished = true
        selectionView.commitPendingOpacityChangeIfNeeded()
        selectionView.detachColorPanelIfOwned()
        for window in overlayWindows {
            window.orderOut(nil)
            window.close()
        }
        NSCursor.arrow.set()
        onFinish?(self, reason)
        selectionView.cleanup()
        return true
    }
}

private extension CaptureSession {
    func bindMultiScreenCallbacks(view: SelectionView) {
        view.onSceneNeedsSync = { [weak self] in self?.syncSecondaryOverlays() }
        view.overlayHostProvider = { [weak self] point in self?.secondaryOverlayHost(for: point) }
        view.onMultiScreenMagnifierSync = { [weak self] point in self?.updateSecondaryMagnifiers(at: point) }
    }

    func secondaryOverlayHost(for primaryLocalPoint: CGPoint) -> SelectionOverlayHost? {
        guard let layout = multiScreenLayout else { return nil }
        let globalPoint = CGPoint(
            x: primaryLocalPoint.x + layout.primaryFrame.minX,
            y: primaryLocalPoint.y + layout.primaryFrame.minY
        )
        guard let tile = layout.tile(containingGlobalPoint: globalPoint),
              tile.displayID != layout.primaryDisplayID,
              let secondary = secondaryViews.first(where: { $0.tile.displayID == tile.displayID })
        else { return nil }
        return SelectionOverlayHost(
            view: secondary,
            originInPrimaryLocal: CGPoint(
                x: tile.frame.minX - layout.primaryFrame.minX,
                y: tile.frame.minY - layout.primaryFrame.minY
            ),
            bounds: secondary.bounds
        )
    }

    func updateSecondaryMagnifiers(at cursorPoint: CGPoint) -> (offsetX: Int, offsetY: Int)? {
        var handled: (offsetX: Int, offsetY: Int)?
        for secondary in secondaryViews {
            if handled == nil, let offsets = secondary.updateMagnifier(forPrimaryLocal: cursorPoint) {
                handled = offsets
            } else {
                secondary.magnifierView.isHidden = true
            }
        }
        return handled
    }
}
