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
            selectionView.showHint("请先选择截图区域")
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

    func selectionGlobalRect() -> CGRect? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        let base = CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: screenFrame)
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
        if let replay = selectionView.replayState {
            let relativeSelection = CGRect(
                x: local.minX - replay.baseRect.minX,
                y: local.minY - replay.baseRect.minY,
                width: local.width,
                height: local.height
            )
            let baseImage = replay.entry.croppedBaseImage
            let pixelRect = CoordinateConverter.pixelCropRect(
                forLocalAppKit: relativeSelection,
                screenSize: replay.baseRect.size,
                imagePixelSize: CGSize(width: baseImage.width, height: baseImage.height)
            )
            let relativeAnnotations = selectionView.annotations.map {
                AnnotationEditing.translated($0, by: CGPoint(x: -replay.baseRect.minX, y: -replay.baseRect.minY))
            }
            return RenderEngine.render(
                image: baseImage,
                pixelRect: pixelRect,
                screenSize: replay.baseRect.size,
                annotations: relativeAnnotations,
                exportStyle: selectionView.activeExportStyle
            )
        }
        if let layout = multiScreenLayout {
            let globalRect = layout.globalRect(fromPrimaryLocal: local)
            return MultiScreenStitcher.render(
                selectionGlobalRect: globalRect,
                layout: layout,
                annotationsInPrimaryLocal: selectionView.annotations,
                exportStyle: selectionView.activeExportStyle
            )
        }
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: local,
            screenSize: screenFrame.size,
            imagePixelSize: CGSize(width: image.width, height: image.height)
        )
        return RenderEngine.render(
            image: image,
            pixelRect: pixelRect,
            screenSize: screenFrame.size,
            annotations: selectionView.annotations,
            exportStyle: selectionView.activeExportStyle
        )
    }

    /// 所有结束路径的唯一出口；幂等，重复调用只执行一次清理。
    @discardableResult
    func finish(reason: FinishReason) -> Bool {
        guard !isFinished else { return false }
        // 后台保存期间禁止 F3 等旧会话导出重入；显式取消或本次保存完成除外。
        if isSaveInProgress, reason != .savePNG, reason != .cancel { return false }
        // 内联精确尺寸输入未回车时，通过全局快捷键（如 F3）导出也需应用已输入的合法尺寸。
        _ = selectionView.commitExactSizeInput()
        switch reason {
        case .copy, .pin, .scrollCapture:
            if !selectionView.hasValidSelection {
                selectionView.showHint("请先选择截图区域")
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
