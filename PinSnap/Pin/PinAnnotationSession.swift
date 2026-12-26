import AppKit

/// Coordinates re-annotation mode and the standalone floating toolbar lifecycle for a single image pin.
@MainActor
final class PinAnnotationSession {
    let item: PinItem
    let canvasView: PinAnnotationCanvasView
    let toolbarPanel: PinAnnotationToolbarPanel
    let logicalSize: CGSize
    let ordersWindowsFront: Bool

    private(set) var isFinished = false
    var onConfirm: ((CGImage) -> Void)?
    var onCancel: (() -> Void)?

    init?(
        item: PinItem,
        preferencesStore: CapturePreferencesStore? = nil,
        ordersWindowsFront: Bool = true
    ) {
        guard case let .image(sourceImage) = item.content,
              let baked = RenderEngine.renderTransformed(image: sourceImage, orientation: item.orientation)
              ?? (item.orientation.isIdentity ? sourceImage : nil)
        else { return nil }

        self.item = item
        self.ordersWindowsFront = ordersWindowsFront
        logicalSize = PinGeometry.rotatedSize(baseSize: item.baseSize, quarterTurns: item.rotationQuarterTurns)

        let toolbarView = ToolbarView(frame: .zero, mode: .pinAnnotation)
        toolbarPanel = PinAnnotationToolbarPanel(toolbarView: toolbarView)
        canvasView = PinAnnotationCanvasView(
            baseImage: baked,
            logicalSize: logicalSize,
            toolbarView: toolbarView,
            preferencesStore: preferencesStore
        )

        canvasView.onConfirm = { [weak self] in self?.confirm() }
        canvasView.onCancel = { [weak self] in self?.cancel() }
        canvasView.onToolbarSizeDidChange = { [weak self] in self?.repositionToolbar() }
    }

    func start() {
        item.window.beginAnnotation(canvasView: canvasView)
        repositionToolbar()
        if ordersWindowsFront {
            NSApp.activate(ignoringOtherApps: true)
            item.window.makeKeyAndOrderFront(nil)
            toolbarPanel.orderFrontRegardless()
        }
        item.window.makeFirstResponder(canvasView)
    }

    func repositionToolbar() {
        toolbarPanel.toolbarView.tooltipController.hide()
        let visibleFrame = item.window.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        toolbarPanel.reposition(aroundPinFrame: item.window.frame, in: visibleFrame)
    }

    func confirm() {
        guard !isFinished else { return }
        guard let bakedResult = canvasView.bakedImage() else {
            item.window.showHUD(L10n.tr("pin.annotation.renderFailed"))
            return
        }
        let callback = onConfirm
        isFinished = true
        cleanup()
        callback?(bakedResult)
    }

    func cancel() {
        guard !isFinished else { return }
        let callback = onCancel
        isFinished = true
        cleanup()
        callback?()
    }

    private func cleanup() {
        canvasView.cleanup()
        toolbarPanel.orderOut(nil)
        toolbarPanel.close()
        item.window.endAnnotation()
        onConfirm = nil
        onCancel = nil
    }
}
