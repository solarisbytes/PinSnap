import AppKit

@MainActor
final class CaptureSession {
    enum FinishReason {
        case copy
        case pin
        case cancel
    }

    let screenFrame: CGRect
    let image: CGImage
    let overlayWindow: OverlayWindow
    let selectionView: SelectionView

    private(set) var isFinished = false
    var onFinish: ((CaptureSession, FinishReason) -> Void)?

    init(screenFrame: CGRect, image: CGImage) {
        self.screenFrame = screenFrame
        self.image = image
        let view = SelectionView(image: image, screenSize: screenFrame.size)
        selectionView = view
        overlayWindow = OverlayWindow(screenFrame: screenFrame, contentView: view)

        view.onCancel = { [weak self] in self?.finish(reason: .cancel) }
        view.onConfirmCopy = { [weak self] in self?.finish(reason: .copy) }
        view.onPinSelection = { [weak self] in self?.finish(reason: .pin) }
    }

    func start() {
        NSApp.activate(ignoringOtherApps: true)
        overlayWindow.makeKeyAndOrderFront(nil)
        overlayWindow.makeFirstResponder(selectionView)
    }

    func selectionGlobalRect() -> CGRect? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        return CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: screenFrame)
    }

    func croppedImage() -> CGImage? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: local,
            screenSize: screenFrame.size,
            imagePixelSize: CGSize(width: image.width, height: image.height)
        )
        return RenderEngine.renderCrop(image: image, pixelRect: pixelRect)
    }

    /// 所有结束路径的唯一出口；幂等，重复调用只执行一次清理。
    func finish(reason: FinishReason) {
        guard !isFinished else { return }
        if reason == .copy || reason == .pin, !selectionView.hasValidSelection {
            selectionView.showHint("请先选择截图区域")
            return
        }
        isFinished = true
        overlayWindow.orderOut(nil)
        overlayWindow.close()
        onFinish?(self, reason)
    }
}
