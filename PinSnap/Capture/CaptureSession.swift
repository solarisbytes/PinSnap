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
    let selectionView: SelectionView

    private(set) var isFinished = false
    var isSaveInProgress = false
    var onFinish: ((CaptureSession, FinishReason) -> Void)?
    var onRequestSavePNG: ((CaptureSession) -> Void)?
    var onRequestOCR: ((CaptureSession) -> Void)?
    var onRequestBarcode: ((CaptureSession) -> Void)?
    var onRequestScrollCapture: ((CaptureSession) -> Void)?

    init(
        screenFrame: CGRect,
        image: CGImage,
        magnifierEnabled: Bool = true,
        windowCandidates: [CGRect] = []
    ) {
        self.screenFrame = screenFrame
        self.image = image
        let view = SelectionView(
            image: image,
            screenSize: screenFrame.size,
            magnifierEnabled: magnifierEnabled,
            windowCandidates: windowCandidates
        )
        selectionView = view
        overlayWindow = OverlayWindow(screenFrame: screenFrame, contentView: view)

        view.onCancel = { [weak self] in self?.finish(reason: .cancel) }
        view.onConfirmCopy = { [weak self] in self?.finish(reason: .copy) }
        view.onPinSelection = { [weak self] in self?.finish(reason: .pin) }
        view.onPickColor = { [weak self] hex in self?.finish(reason: .colorPick(hex)) }
        view.onSavePNG = { [weak self] in
            guard let self else { return }
            guard selectionView.hasValidSelection else {
                selectionView.showHint("请先选择截图区域")
                return
            }
            onRequestSavePNG?(self)
        }
        view.onOCR = { [weak self] in
            guard let self else { return }
            guard selectionView.hasValidSelection else {
                selectionView.showHint("请先选择截图区域")
                return
            }
            onRequestOCR?(self)
        }
        view.onBarcode = { [weak self] in
            guard let self else { return }
            guard selectionView.hasValidSelection else {
                selectionView.showHint("请先选择截图区域")
                return
            }
            onRequestBarcode?(self)
        }
        view.onScrollCapture = { [weak self] in
            guard let self else { return }
            guard selectionView.hasValidSelection else {
                selectionView.showHint("请先选择截图区域")
                return
            }
            if let onRequestScrollCapture {
                onRequestScrollCapture(self)
            } else {
                finish(reason: .scrollCapture)
            }
        }
    }

    func start(ordersFront: Bool = true) {
        if ordersFront {
            NSApp.activate(ignoringOtherApps: true)
            overlayWindow.makeKeyAndOrderFront(nil)
        }
        let mouseLocation = NSEvent.mouseLocation
        let localPoint = CGPoint(
            x: mouseLocation.x - screenFrame.minX,
            y: mouseLocation.y - screenFrame.minY
        )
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
        overlayWindow.orderOut(nil)
        overlayWindow.close()
        NSCursor.arrow.set()
        onFinish?(self, reason)
        selectionView.cleanup()
        return true
    }
}
