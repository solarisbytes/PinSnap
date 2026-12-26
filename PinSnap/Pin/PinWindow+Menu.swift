import AppKit

extension PinWindow {
    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        addPrimaryMenuItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(makeOpacityMenuItem())
        let thumbnailItem = makeMenuItem(
            L10n.tr("pin.menu.thumbnail"),
            action: #selector(toggleThumbnailClicked)
        )
        thumbnailItem.state = isThumbnailMode ? .on : .off
        menu.addItem(thumbnailItem)
        let shadowTitle = hasBakedShadow
            ? L10n.tr("pin.menu.shadow.baked")
            : L10n.tr("pin.menu.shadow")
        let shadowItem = makeMenuItem(shadowTitle, action: #selector(toggleShadowClicked))
        shadowItem.state = (!hasBakedShadow && isShadowEnabled) ? .on : .off
        shadowItem.isEnabled = !hasBakedShadow
        menu.addItem(shadowItem)
        menu.addItem(makeCornerRadiusMenuItem())
        menu.addItem(makeMenuItem(
            L10n.tr("pin.menu.replaceClipboard"),
            action: #selector(replaceClicked)
        ))
        if case .image = contentKind {
            menu.addItem(.separator())
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.rotateCCW"),
                action: #selector(rotateCCWClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.rotateCW"),
                action: #selector(rotateCWClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.flipH"),
                action: #selector(flipHorizontalClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.flipV"),
                action: #selector(flipVerticalClicked)
            ))
        }
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(
            L10n.tr("pin.menu.mouseThrough"),
            action: #selector(enableMouseThrough)
        ))
        menu.addItem(makeMenuItem(L10n.tr("pin.menu.close"), action: #selector(closeClicked)))
        menu.addItem(makeMenuItem(L10n.tr("pin.menu.destroy"), action: #selector(destroyClicked)))
        return menu
    }

    private func addPrimaryMenuItems(to menu: NSMenu) {
        switch contentKind {
        case .image:
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.annotate"),
                action: #selector(annotateClicked)
            ))
            if isWhiteboard {
                menu.addItem(makeMenuItem(
                    L10n.tr("pin.menu.clearWhiteboard"),
                    action: #selector(clearWhiteboardClicked)
                ))
            }
            menu.addItem(makeMenuItem(L10n.tr("pin.menu.copyImage"), action: #selector(copyClicked)))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.quickSave"),
                action: #selector(quickSaveClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.saveImage"),
                action: #selector(savePNGClicked)
            ))
            menu.addItem(makeMenuItem(L10n.tr("pin.menu.ocr"), action: #selector(ocrClicked)))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.barcode"),
                action: #selector(barcodeClicked)
            ))
        case .color:
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyColor"),
                action: #selector(copyTextClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyColorImage"),
                action: #selector(copyClicked)
            ))
        case .richText, .text:
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyText"),
                action: #selector(copyTextClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.copyCardImage"),
                action: #selector(copyClicked)
            ))
            menu.addItem(makeMenuItem(
                L10n.tr("pin.menu.beautifyCode"),
                action: #selector(beautifyCodeClicked)
            ))
        }
    }

    private func makeOpacityMenuItem() -> NSMenuItem {
        let opacityItem = NSMenuItem(
            title: L10n.tr("pin.menu.opacity"),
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
            L10n.tr("pin.menu.opacity.more"),
            action: #selector(decreaseOpacity)
        ))
        opacityMenu.addItem(makeMenuItem(
            L10n.tr("pin.menu.opacity.less"),
            action: #selector(increaseOpacity)
        ))
        opacityItem.submenu = opacityMenu
        return opacityItem
    }

    private func makeCornerRadiusMenuItem() -> NSMenuItem {
        if hasBakedShadow || hasBakedCornerRadius {
            let item = NSMenuItem(
                title: L10n.tr("pin.menu.cornerRadius.baked"),
                action: nil,
                keyEquivalent: ""
            )
            item.isEnabled = false
            return item
        }
        let radiusItem = NSMenuItem(
            title: L10n.tr("pin.menu.cornerRadius"),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu()
        for preset in PinGeometry.cornerRadiusPresets {
            let intValue = Int(preset)
            let title = intValue == 0 ? L10n.tr("pin.menu.cornerRadius.none") : "\(intValue)pt"
            let item = makeMenuItem(title, action: #selector(setCornerRadiusPreset(_:)))
            item.tag = intValue
            item.state = abs(cornerRadius - preset) < 0.25 ? .on : .off
            submenu.addItem(item)
        }
        radiusItem.submenu = submenu
        return radiusItem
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
    private func setCornerRadiusPreset(_ sender: NSMenuItem) {
        let radius = PinGeometry.clampedCornerRadius(CGFloat(sender.tag))
        actionDelegate?.pinWindow(self, didChangeCornerRadius: radius)
    }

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
