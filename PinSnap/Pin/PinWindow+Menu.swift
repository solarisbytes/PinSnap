import AppKit

extension PinWindow {
    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        addPrimaryMenuItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(makeOpacityMenuItem())
        let thumbnailItem = makeMenuItem(
            L10n.tr("pin.menu.thumbnail", fallback: "缩略图模式 (T)"),
            action: #selector(toggleThumbnailClicked)
        )
        thumbnailItem.state = isThumbnailMode ? .on : .off
        menu.addItem(thumbnailItem)
        let shadowTitle = hasBakedShadow
            ? L10n.tr("pin.menu.shadow.baked", fallback: "窗口阴影（已含导出阴影）")
            : L10n.tr("pin.menu.shadow", fallback: "窗口阴影")
        let shadowItem = makeMenuItem(shadowTitle, action: #selector(toggleShadowClicked))
        shadowItem.state = (!hasBakedShadow && isShadowEnabled) ? .on : .off
        shadowItem.isEnabled = !hasBakedShadow
        menu.addItem(shadowItem)
        menu.addItem(makeMenuItem(
            L10n.tr("pin.menu.replaceClipboard", fallback: "从剪贴板替换内容 (⌘V)"),
            action: #selector(replaceClicked)
        ))
        if case .image = contentKind {
            menu.addItem(.separator())
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.rotateCCW", fallback: "逆时针旋转 90° (1)"),
                action: #selector(rotateCCWClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.rotateCW", fallback: "顺时针旋转 90° (2)"),
                action: #selector(rotateCWClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.flipH", fallback: "水平翻转 (3)"),
                action: #selector(flipHorizontalClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.flipV", fallback: "垂直翻转 (4)"),
                action: #selector(flipVerticalClicked)
            ))
        }
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            L10n.tr("pin.menu.mouseThrough", fallback: "开启鼠标穿透"),
            action: #selector(enableMouseThrough)
        ))
        menu.addItem(makeMenuItem(L10n.tr("pin.menu.close", fallback: "关闭贴图"), action: #selector(closeClicked)))
        menu.addItem(makeMenuItem(L10n.tr("pin.menu.destroy", fallback: "彻底销毁贴图"), action: #selector(destroyClicked)))
        return menu
    }

    private func addPrimaryMenuItems(to menu: NSMenu) {
        switch contentKind {
        case .image:
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.annotate", fallback: "标注 (Space)"),
                action: #selector(annotateClicked)
            ))
            if isWhiteboard {
                menu.addItem(makeMenuItem(
                    L10n.tr("pin.menu.clearWhiteboard", fallback: "清空画布"),
                    action: #selector(clearWhiteboardClicked)
                ))
            }
            menu.addItem(makeMenuItem(L10n.tr("pin.menu.copyImage", fallback: "复制图像"), action: #selector(copyClicked)))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.quickSave", fallback: "快捷保存"),
                action: #selector(quickSaveClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.saveImage", fallback: "保存图像…"),
                action: #selector(savePNGClicked)
            ))
            menu.addItem(makeMenuItem(L10n.tr("pin.menu.ocr", fallback: "识别文字"), action: #selector(ocrClicked)))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.barcode", fallback: "识别二维码 / 条形码"),
                action: #selector(barcodeClicked)
            ))
        case .color:
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyColor", fallback: "复制色值"),
                action: #selector(copyTextClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyColorImage", fallback: "复制色卡图像"),
                action: #selector(copyClicked)
            ))
        case .richText, .text:
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyText", fallback: "复制文本"),
                action: #selector(copyTextClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyCardImage", fallback: "复制卡片图像"),
                action: #selector(copyClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.beautifyCode", fallback: "美化为代码卡片…"),
                action: #selector(beautifyCodeClicked)
            ))
        }
    }

    private func makeOpacityMenuItem() -> NSMenuItem {
        let opacityItem = NSMenuItem(
            title: L10n.tr("pin.menu.opacity", fallback: "透明度"),
            action: nil,
            keyEquivalent: ""
        )
        let opacityMenu = NSMenu()
        for percent in [100, 80, 60, 40, 20] {
            let item = makeMenuItem("\(percent)%", action: #selector(setOpacityPreset(_:)))
            item.tag = percent
            item.state = abs(currentOpacity - CGFloat(percent) / 100) < 0.03 ? .on : .off
            opacityMenu.addItem(item)
        }
        opacityMenu.addItem(.separator())
        opacityMenu.addItem(makeMenuItem(
            L10n.tr("pin.menu.opacity.more", fallback: "增加透明度（更透明）"),
            action: #selector(decreaseOpacity)
        ))
        opacityMenu.addItem(makeMenuItem(
            L10n.tr("pin.menu.opacity.less", fallback: "降低透明度（更清晰）"),
            action: #selector(increaseOpacity)
        ))
        opacityItem.submenu = opacityMenu
        return opacityItem
    }

    private func makeMenuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc
    private func annotateClicked() { actionDelegate?.pinWindowDidRequestAnnotate(self) }
    @objc
    private func clearWhiteboardClicked() { actionDelegate?.pinWindowDidRequestClearWhiteboard(self) }
    @objc
    private func copyClicked() { actionDelegate?.pinWindowDidRequestCopy(self) }
    @objc
    private func copyTextClicked() { actionDelegate?.pinWindowDidRequestCopyText(self) }
    @objc
    private func beautifyCodeClicked() { actionDelegate?.pinWindowDidRequestBeautifyCode(self) }
    @objc
    private func quickSaveClicked() { actionDelegate?.pinWindowDidRequestQuickSave(self) }
    @objc
    private func savePNGClicked() { actionDelegate?.pinWindowDidRequestSavePNG(self) }
    @objc
    private func ocrClicked() { actionDelegate?.pinWindowDidRequestOCR(self) }
    @objc
    private func barcodeClicked() { actionDelegate?.pinWindowDidRequestBarcode(self) }
    @objc
    private func closeClicked() { actionDelegate?.pinWindowDidRequestClose(self) }
    @objc
    private func destroyClicked() { actionDelegate?.pinWindowDidRequestDestroy(self) }
    @objc
    private func toggleThumbnailClicked() { actionDelegate?.pinWindowDidRequestToggleThumbnail(self) }
    @objc
    private func toggleShadowClicked() { actionDelegate?.pinWindowDidRequestToggleShadow(self) }
    @objc
    private func replaceClicked() { actionDelegate?.pinWindowDidRequestReplaceFromClipboard(self) }
    @objc
    private func rotateCCWClicked() { actionDelegate?.pinWindow(self, didRotateBy: -1) }
    @objc
    private func rotateCWClicked() { actionDelegate?.pinWindow(self, didRotateBy: 1) }
    @objc
    private func flipHorizontalClicked() { actionDelegate?.pinWindowDidFlipHorizontal(self) }
    @objc
    private func flipVerticalClicked() { actionDelegate?.pinWindowDidFlipVertical(self) }
    @objc
    private func enableMouseThrough() { actionDelegate?.pinWindow(self, didToggleMouseTransparent: true) }

    @objc
    private func setOpacityPreset(_ sender: NSMenuItem) {
        let nextOpacity = PinGeometry.clampedOpacity(CGFloat(sender.tag) / 100)
        actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
        showHUD("\(Int((nextOpacity * 100).rounded()))%")
    }

    @objc
    func decreaseOpacity() {
        let nextOpacity = PinGeometry.clampedOpacity(currentOpacity - 0.1)
        actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
        showHUD("\(Int((nextOpacity * 100).rounded()))%")
    }

    @objc
    func increaseOpacity() {
        let nextOpacity = PinGeometry.clampedOpacity(currentOpacity + 0.1)
        actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
        showHUD("\(Int((nextOpacity * 100).rounded()))%")
    }
}

@MainActor
final class PinContainerView: NSView {
    weak var windowOwner: PinWindow?
    private var mouseDownScreenPoint: CGPoint?
    private var windowOriginAtMouseDown: CGPoint?
    private var didDrag = false
    private let dragThreshold: CGFloat = 3.0

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    override func mouseDown(with _: NSEvent) {
        windowOwner?.makeKey()
        mouseDownScreenPoint = NSEvent.mouseLocation
        windowOriginAtMouseDown = windowOwner?.frame.origin
        didDrag = false
    }

    override func mouseDragged(with _: NSEvent) {
        guard let windowOwner, !windowOwner.isAnnotating,
              let startMouse = mouseDownScreenPoint,
              let startOrigin = windowOriginAtMouseDown
        else { return }
        let currentMouse = NSEvent.mouseLocation
        let dx = currentMouse.x - startMouse.x
        let dy = currentMouse.y - startMouse.y
        if !didDrag, hypot(dx, dy) >= dragThreshold { didDrag = true }
        if didDrag {
            windowOwner.setFrameOrigin(CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasDrag = didDrag
        mouseDownScreenPoint = nil
        windowOriginAtMouseDown = nil
        didDrag = false
        guard !wasDrag, event.clickCount >= 2, let windowOwner, !windowOwner.isAnnotating else { return }
        if windowOwner.isThumbnailMode {
            windowOwner.actionDelegate?.pinWindowDidRequestToggleThumbnail(windowOwner)
        } else {
            windowOwner.actionDelegate?.pinWindowDidRequestClose(windowOwner)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let windowOwner, !windowOwner.isAnnotating else { return }
        NSMenu.popUpContextMenu(windowOwner.makeContextMenu(), with: event, for: self)
    }

    override func scrollWheel(with event: NSEvent) {
        windowOwner?.handleScroll(with: event)
    }

    override func keyDown(with event: NSEvent) {
        windowOwner?.keyDown(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]
        return (urls?.isEmpty == false) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let windowOwner,
              let urls = sender.draggingPasteboard.readObjects(
                  forClasses: [NSURL.self],
                  options: [.urlReadingFileURLsOnly: true]
              ) as? [URL],
              !urls.isEmpty
        else { return false }
        windowOwner.actionDelegate?.pinWindow(windowOwner, didDropFileURLs: urls)
        return true
    }
}
