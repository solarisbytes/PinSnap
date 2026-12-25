import AppKit

@MainActor
final class PinManager: PinWindowActionDelegate {
    private(set) var items: [PinItem] = []
    private var cascadeIndex = 0
    var ordersWindowsFront = true

    var onCopyImage: ((CGImage, CGSize) -> Void)?
    var onCopyText: ((String) -> Void)?
    var onSavePNG: ((CGImage) -> Void)?
    var onOCR: ((CGImage) -> Void)?
    var onBarcode: ((CGImage) -> Void)?
    var onMouseThroughChanged: (() -> Void)?

    init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc
    private func handleScreenParametersDidChange() {
        clampAllPinsToVisibleScreens()
    }

    @discardableResult
    func addPin(image: CGImage, frame: CGRect, hasBakedShadow: Bool = false) -> PinItem {
        addPin(content: .image(image), frame: frame, baseSize: frame.size, hasBakedShadow: hasBakedShadow)
    }

    @discardableResult
    func addPin(content: PinContent, frame: CGRect, baseSize: CGSize, hasBakedShadow: Bool = false) -> PinItem {
        let window = PinWindow(content: content, frame: frame, baseSize: baseSize, hasBakedShadow: hasBakedShadow)
        window.actionDelegate = self
        let item = PinItem(content: content, window: window, baseSize: baseSize)
        items.append(item)
        if ordersWindowsFront {
            window.orderFront(nil)
        }
        return item
    }

    /// 从剪贴板载荷创建贴图，放置在鼠标所在屏幕中心附近并级联偏移。
    @discardableResult
    func addClipboardPin(payload: PasteboardPinPayload, on screen: NSScreen) -> PinItem {
        let visibleFrame = screen.visibleFrame
        let size: CGSize
        let content: PinContent

        switch payload {
        case let .image(cgImage):
            content = .image(cgImage)
            size = PinGeometry.initialImagePointSize(
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                screenScale: screen.backingScaleFactor,
                visibleFrame: visibleFrame
            )
        case let .color(hex, color):
            content = .color(hex: hex, color: color)
            size = CGSize(width: 240, height: 160)
        case let .text(text):
            content = .text(text)
            size = TextCardPinView.preferredSize(for: text, visibleFrame: visibleFrame)
        }

        let frame = PinGeometry.cascadeFrame(size: size, in: visibleFrame, cascadeIndex: cascadeIndex)
        cascadeIndex += 1
        return addPin(content: content, frame: frame, baseSize: size)
    }

    func closePin(_ item: PinItem) {
        items.removeAll { $0.id == item.id }
        item.window.actionDelegate = nil
        item.window.orderOut(nil)
        item.window.close()
    }

    func closeAll() {
        let current = items
        items.removeAll()
        for item in current {
            item.window.actionDelegate = nil
            item.window.orderOut(nil)
            item.window.close()
        }
    }

    /// 恢复所有贴图接收鼠标事件；返回实际恢复的贴图数量（幂等）。
    @discardableResult
    func restoreAllMouseEvents() -> Int {
        var restoredCount = 0
        for item in items where item.window.ignoresMouseEvents || item.isMouseTransparent {
            item.window.ignoresMouseEvents = false
            item.isMouseTransparent = false
            restoredCount += 1
        }
        if restoredCount > 0 {
            onMouseThroughChanged?()
        }
        return restoredCount
    }

    var mouseTransparentCount: Int {
        items.filter(\.window.ignoresMouseEvents).count
    }

    func clampAllPinsToVisibleScreens() {
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        guard !visibleFrames.isEmpty else { return }
        for item in items {
            let current = item.window.frame
            let clamped = PinGeometry.clampFrame(current, toVisibleScreens: visibleFrames)
            if clamped != current {
                if current.width > 0, abs(clamped.width - current.width) > 0.5 {
                    let rawScale = item.scale * (clamped.width / current.width)
                    // 仅当目标尺寸落在合法缩放范围内时夹紧到 [minScale, maxScale]；屏幕极小时保留实际比例以免后续滚轮跳变。
                    let nextScale = min(max(rawScale, 0.01), PinGeometry.maxScale)
                    item.scale = nextScale
                    item.window.currentScale = nextScale
                }
                item.window.setFrame(clamped, display: true)
            }
        }
    }

    // MARK: - PinWindowActionDelegate

    func pinWindowDidRequestClose(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        closePin(item)
    }

    func pinWindowDidRequestCopy(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              let image = exportableImage(for: item)
        else { return }
        onCopyImage?(image, window.frame.size)
    }

    func pinWindowDidRequestCopyText(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        switch item.content {
        case let .color(hex, _):
            onCopyText?(hex)
        case let .text(text):
            onCopyText?(text)
        case .image:
            break
        }
    }

    func pinWindowDidRequestSavePNG(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              let image = exportableImage(for: item)
        else { return }
        onSavePNG?(image)
    }

    func pinWindowDidRequestOCR(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case let .image(cgImage) = item.content
        else { return }
        let rendered = RenderEngine
            .renderTransformed(image: cgImage, orientation: item.orientation) ?? cgImage
        onOCR?(rendered)
    }

    func pinWindowDidRequestBarcode(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case let .image(cgImage) = item.content
        else { return }
        let rendered = RenderEngine
            .renderTransformed(image: cgImage, orientation: item.orientation) ?? cgImage
        onBarcode?(rendered)
    }

    private func exportableImage(for item: PinItem) -> CGImage? {
        switch item.content {
        case let .image(cgImage):
            RenderEngine.renderTransformed(image: cgImage, orientation: item.orientation) ?? cgImage
        case .color, .text:
            item.window.snapshotImage()
        }
    }

    func pinWindow(_ window: PinWindow, didChangeOpacity opacity: CGFloat) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        let clamped = PinGeometry.clampedOpacity(opacity)
        item.opacity = clamped
        window.currentOpacity = clamped
    }

    func pinWindow(_ window: PinWindow, didToggleMouseTransparent enabled: Bool) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        item.isMouseTransparent = enabled
        onMouseThroughChanged?()
    }

    func pinWindow(_ window: PinWindow, didRotateBy quarterTurnDelta: Int) {
        guard let item = items.first(where: { $0.window === window }),
              case .image = item.content
        else { return }
        let nextOrientation = item.orientation.rotated(by: quarterTurnDelta)
        let shouldSwap = abs(quarterTurnDelta) % 2 == 1
        item.orientation = nextOrientation
        window.orientation = nextOrientation
        if shouldSwap {
            let rotated = PinGeometry.rotatedFrame(currentFrame: window.frame)
            window.setFrame(rotated, display: true)
        }
        window.showHUD("\(nextOrientation.quarterTurns * 90)°")
    }

    func pinWindowDidFlipHorizontal(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case .image = item.content
        else { return }
        let nextOrientation = item.orientation.flippedHorizontally()
        item.orientation = nextOrientation
        window.orientation = nextOrientation
        window.showHUD(nextOrientation.isFlippedHorizontal ? "水平翻转" : "恢复水平方向")
    }

    func pinWindowDidFlipVertical(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case .image = item.content
        else { return }
        let nextOrientation = item.orientation.flippedVertically()
        item.orientation = nextOrientation
        window.orientation = nextOrientation
        window.showHUD(nextOrientation.isFlippedVertical ? "垂直翻转" : "恢复垂直方向")
    }

    func pinWindow(_ window: PinWindow, didZoomToScale scale: CGFloat, anchorInGlobal: CGPoint) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        let rotatedBase = PinGeometry.rotatedSize(baseSize: item.baseSize, quarterTurns: item.rotationQuarterTurns)
        let result = PinGeometry.zoomedFrame(
            currentFrame: window.frame,
            baseSize: rotatedBase,
            currentScale: item.scale,
            proposedScale: scale,
            anchorInGlobal: anchorInGlobal
        )
        item.scale = result.scale
        window.currentScale = result.scale
        window.setFrame(result.frame, display: true)
    }
}
