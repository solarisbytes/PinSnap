import AppKit
import Carbon.HIToolbox

@MainActor
protocol PinWindowActionDelegate: AnyObject {
    func pinWindowDidRequestClose(_ window: PinWindow)
    func pinWindowDidRequestCopy(_ window: PinWindow)
    func pinWindowDidRequestCopyText(_ window: PinWindow)
    func pinWindowDidRequestSavePNG(_ window: PinWindow)
    func pinWindowDidRequestOCR(_ window: PinWindow)
    func pinWindowDidRequestBarcode(_ window: PinWindow)
    func pinWindow(_ window: PinWindow, didChangeOpacity opacity: CGFloat)
    func pinWindow(_ window: PinWindow, didToggleMouseTransparent enabled: Bool)
    func pinWindow(_ window: PinWindow, didRotateBy quarterTurnDelta: Int)
    func pinWindowDidFlipHorizontal(_ window: PinWindow)
    func pinWindowDidFlipVertical(_ window: PinWindow)
    func pinWindow(_ window: PinWindow, didZoomToScale scale: CGFloat, anchorInGlobal: CGPoint)
}

final class PinWindow: NSPanel {
    weak var actionDelegate: PinWindowActionDelegate?
    let contentKind: PinContent
    let baseSize: CGSize
    var currentScale: CGFloat = 1.0
    var currentOpacity: CGFloat = 1.0 {
        didSet { alphaValue = currentOpacity }
    }

    var orientation: PinOrientation = .identity {
        didSet {
            if let imageView = pinContentView as? ImagePinView {
                imageView.orientation = orientation
            }
        }
    }

    var rotationQuarterTurns: Int {
        get { orientation.quarterTurns }
        set { orientation.quarterTurns = PinGeometry.normalizedQuarterTurns(newValue) }
    }

    private let pinContentView: NSView
    private let hudBadge = PinHUDBadgeView()
    private var hudHideGeneration = 0
    private var hudHideWorkItem: DispatchWorkItem?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(content: PinContent, frame: CGRect, baseSize: CGSize, hasBakedShadow: Bool = false) {
        contentKind = content
        self.baseSize = baseSize
        switch content {
        case let .image(cgImage):
            pinContentView = ImagePinView(image: cgImage)
        case let .color(hex, color):
            pinContentView = ColorCardPinView(hex: hex, color: color)
        case let .text(text):
            pinContentView = TextCardPinView(text: text)
        }

        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = true
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = !hasBakedShadow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let container = PinContainerView(frame: CGRect(origin: .zero, size: frame.size))
        container.windowOwner = self
        pinContentView.frame = container.bounds
        pinContentView.autoresizingMask = [.width, .height]
        container.addSubview(pinContentView)

        hudBadge.isHidden = true
        container.addSubview(hudBadge)
        contentView = container
        setFrame(frame, display: true)
    }

    func showHUD(_ text: String) {
        hudHideWorkItem?.cancel()
        hudBadge.text = text
        let badgeSize = hudBadge.fittingSize
        if let container = contentView {
            let originX = max(6, (container.bounds.width - badgeSize.width) / 2)
            let originY = max(6, container.bounds.height - badgeSize.height - 10)
            hudBadge.frame = CGRect(origin: CGPoint(x: originX, y: originY), size: badgeSize)
        }
        hudBadge.layer?.removeAllAnimations()
        hudBadge.alphaValue = 1
        hudBadge.isHidden = false
        hudHideGeneration += 1
        let generation = hudHideGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, hudHideGeneration == generation else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                self.hudBadge.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.hudHideGeneration == generation else { return }
                    self.hudBadge.isHidden = true
                    self.hudHideWorkItem = nil
                }
            }
        }
        hudHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: workItem)
    }

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        addPrimaryMenuItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(makeOpacityMenuItem())
        if case .image = contentKind {
            menu.addItem(makeMenuItem("逆时针旋转 90° (1)", action: #selector(rotateCCWClicked)))
            menu.addItem(makeMenuItem("顺时针旋转 90° (2)", action: #selector(rotateCWClicked)))
            menu.addItem(makeMenuItem("水平翻转 (3)", action: #selector(flipHorizontalClicked)))
            menu.addItem(makeMenuItem("垂直翻转 (4)", action: #selector(flipVerticalClicked)))
        }
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("开启鼠标穿透", action: #selector(enableMouseThrough)))
        menu.addItem(makeMenuItem("关闭贴图", action: #selector(closeClicked)))
        return menu
    }

    private func addPrimaryMenuItems(to menu: NSMenu) {
        switch contentKind {
        case .image:
            menu.addItem(makeMenuItem("复制图像", action: #selector(copyClicked)))
            menu.addItem(makeMenuItem("保存 PNG…", action: #selector(savePNGClicked)))
            menu.addItem(makeMenuItem("识别文字", action: #selector(ocrClicked)))
            menu.addItem(makeMenuItem("识别二维码 / 条形码", action: #selector(barcodeClicked)))
        case .color:
            menu.addItem(makeMenuItem("复制色值", action: #selector(copyTextClicked)))
            menu.addItem(makeMenuItem("复制色卡图像", action: #selector(copyClicked)))
        case .text:
            menu.addItem(makeMenuItem("复制文本", action: #selector(copyTextClicked)))
            menu.addItem(makeMenuItem("复制卡片图像", action: #selector(copyClicked)))
        }
    }

    private func makeOpacityMenuItem() -> NSMenuItem {
        let opacityItem = NSMenuItem(title: "透明度", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for percent in [100, 80, 60, 40, 20] {
            let item = makeMenuItem("\(percent)%", action: #selector(setOpacityPreset(_:)))
            item.tag = percent
            item.state = abs(currentOpacity - CGFloat(percent) / 100) < 0.03 ? .on : .off
            opacityMenu.addItem(item)
        }
        opacityMenu.addItem(.separator())
        opacityMenu.addItem(makeMenuItem("增加透明度（更透明）", action: #selector(decreaseOpacity)))
        opacityMenu.addItem(makeMenuItem("降低透明度（更清晰）", action: #selector(increaseOpacity)))
        opacityItem.submenu = opacityMenu
        return opacityItem
    }

    private func makeMenuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    func snapshotImage() -> CGImage? {
        guard let bitmap = pinContentView.bitmapImageRepForCachingDisplay(in: pinContentView.bounds) else {
            return nil
        }
        pinContentView.cacheDisplay(in: pinContentView.bounds, to: bitmap)
        return bitmap.cgImage
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            actionDelegate?.pinWindowDidRequestClose(self)
        case kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4:
            handleImageTransformKey(Int(event.keyCode))
        case kVK_ANSI_Minus:
            decreaseOpacity()
        case kVK_ANSI_Equal:
            increaseOpacity()
        default:
            super.keyDown(with: event)
        }
    }

    private func handleImageTransformKey(_ keyCode: Int) {
        guard case .image = contentKind else { return }
        switch keyCode {
        case kVK_ANSI_1: actionDelegate?.pinWindow(self, didRotateBy: -1)
        case kVK_ANSI_2: actionDelegate?.pinWindow(self, didRotateBy: 1)
        case kVK_ANSI_3: actionDelegate?.pinWindowDidFlipHorizontal(self)
        case kVK_ANSI_4: actionDelegate?.pinWindowDidFlipVertical(self)
        default: break
        }
    }

    func handleScroll(with event: NSEvent) {
        let rawDelta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.012 : event.scrollingDeltaY * 0.08
        guard abs(rawDelta) > 0.0001 else { return }

        if event.modifierFlags.contains(.control) {
            let nextOpacity = PinGeometry.clampedOpacity(currentOpacity + rawDelta * 0.6)
            actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
            showHUD("\(Int((nextOpacity * 100).rounded()))%")
        } else {
            let zoomFactor = exp(rawDelta)
            let proposedScale = PinGeometry.clampedScale(currentScale * zoomFactor)
            let anchorInGlobal = convertPoint(toScreen: event.locationInWindow)
            actionDelegate?.pinWindow(self, didZoomToScale: proposedScale, anchorInGlobal: anchorInGlobal)
            showHUD("\(Int((currentScale * 100).rounded()))%")
        }
    }

    @objc
    private func copyClicked() { actionDelegate?.pinWindowDidRequestCopy(self) }
    @objc
    private func copyTextClicked() { actionDelegate?.pinWindowDidRequestCopyText(self) }
    @objc
    private func savePNGClicked() { actionDelegate?.pinWindowDidRequestSavePNG(self) }
    @objc
    private func ocrClicked() { actionDelegate?.pinWindowDidRequestOCR(self) }
    @objc
    private func barcodeClicked() { actionDelegate?.pinWindowDidRequestBarcode(self) }
    @objc
    private func closeClicked() { actionDelegate?.pinWindowDidRequestClose(self) }
    @objc
    private func rotateCCWClicked() { actionDelegate?.pinWindow(self, didRotateBy: -1) }
    @objc
    private func rotateCWClicked() { actionDelegate?.pinWindow(self, didRotateBy: 1) }
    @objc
    private func flipHorizontalClicked() { actionDelegate?.pinWindowDidFlipHorizontal(self) }
    @objc
    private func flipVerticalClicked() { actionDelegate?.pinWindowDidFlipVertical(self) }

    @objc
    private func enableMouseThrough() {
        actionDelegate?.pinWindow(self, didToggleMouseTransparent: true)
    }

    @objc
    private func setOpacityPreset(_ sender: NSMenuItem) {
        let nextOpacity = PinGeometry.clampedOpacity(CGFloat(sender.tag) / 100)
        actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
        showHUD("\(Int((nextOpacity * 100).rounded()))%")
    }

    @objc
    private func decreaseOpacity() {
        let nextOpacity = PinGeometry.clampedOpacity(currentOpacity - 0.1)
        actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
        showHUD("\(Int((nextOpacity * 100).rounded()))%")
    }

    @objc
    private func increaseOpacity() {
        let nextOpacity = PinGeometry.clampedOpacity(currentOpacity + 0.1)
        actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
        showHUD("\(Int((nextOpacity * 100).rounded()))%")
    }
}

@MainActor
private final class PinContainerView: NSView {
    weak var windowOwner: PinWindow?
    private var mouseDownScreenPoint: CGPoint?
    private var windowOriginAtMouseDown: CGPoint?
    private var didDrag = false
    private let dragThreshold: CGFloat = 3.0

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    override func mouseDown(with _: NSEvent) {
        windowOwner?.makeKey()
        mouseDownScreenPoint = NSEvent.mouseLocation
        windowOriginAtMouseDown = windowOwner?.frame.origin
        didDrag = false
    }

    override func mouseDragged(with _: NSEvent) {
        guard let windowOwner,
              let startMouse = mouseDownScreenPoint,
              let startOrigin = windowOriginAtMouseDown
        else { return }
        let currentMouse = NSEvent.mouseLocation
        let dx = currentMouse.x - startMouse.x
        let dy = currentMouse.y - startMouse.y
        if !didDrag, hypot(dx, dy) >= dragThreshold {
            didDrag = true
        }
        if didDrag {
            windowOwner.setFrameOrigin(CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasDrag = didDrag
        mouseDownScreenPoint = nil
        windowOriginAtMouseDown = nil
        didDrag = false
        if !wasDrag, event.clickCount >= 2, let windowOwner {
            windowOwner.actionDelegate?.pinWindowDidRequestClose(windowOwner)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let windowOwner else { return }
        NSMenu.popUpContextMenu(windowOwner.makeContextMenu(), with: event, for: self)
    }

    override func scrollWheel(with event: NSEvent) {
        windowOwner?.handleScroll(with: event)
    }

    override func keyDown(with event: NSEvent) {
        windowOwner?.keyDown(with: event)
    }
}
