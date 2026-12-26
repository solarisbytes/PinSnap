import AppKit

extension PinManager {
    func pinWindowDidRequestClose(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        closePin(item, recordForReopen: true)
    }

    func pinWindowDidRequestDestroy(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        destroyPin(item)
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
        case let .color(hex, _): onCopyText?(hex)
        case let .richText(payload): onCopyText?(payload.plainText)
        case let .text(text): onCopyText?(text)
        case .image: break
        }
    }

    func pinWindowDidRequestBeautifyCode(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        switch item.content {
        case let .richText(payload): onBeautifyCodeText?(payload.plainText)
        case let .text(text): onBeautifyCodeText?(text)
        case .image, .color: break
        }
    }

    func pinWindowDidRequestSavePNG(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              let image = exportableImage(for: item)
        else { return }
        onSaveImage?(image)
    }

    func pinWindowDidRequestQuickSave(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              let image = exportableImage(for: item)
        else { return }
        onQuickSaveImage?(image)
    }

    func pinWindowDidRequestOCR(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case let .image(cgImage) = item.content
        else { return }
        guard let rendered = RenderEngine.renderTransformed(image: cgImage, orientation: item.orientation) else {
            item.window.showHUD(L10n.tr("pin.orientation.failed"))
            return
        }
        onOCR?(rendered)
    }

    func pinWindowDidRequestBarcode(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case let .image(cgImage) = item.content
        else { return }
        guard let rendered = RenderEngine.renderTransformed(image: cgImage, orientation: item.orientation) else {
            item.window.showHUD(L10n.tr("pin.orientation.failed"))
            return
        }
        onBarcode?(rendered)
    }

    func pinWindowDidRequestToggleThumbnail(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        toggleThumbnailMode(for: item)
    }

    func pinWindowDidRequestToggleShadow(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        toggleShadow(for: item)
    }

    func pinWindow(_ window: PinWindow, didChangeCornerRadius radius: CGFloat) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        setCornerRadius(radius, for: item)
    }

    func pinWindowDidRequestReplaceFromClipboard(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        onReplaceFromClipboard?(item)
    }

    func pinWindowDidRequestAnnotate(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        beginAnnotation(for: item)
    }

    func pinWindowDidRequestClearWhiteboard(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        clearWhiteboard(for: item)
    }

    func pinWindow(_ window: PinWindow, didDropFileURLs urls: [URL]) {
        let item = items.first { $0.window === window }
        onDropExternalImageFiles?(urls, item)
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
              case .image = item.content,
              !item.isThumbnailMode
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
              case .image = item.content,
              !item.isThumbnailMode
        else { return }
        let nextOrientation = item.orientation.flippedHorizontally()
        item.orientation = nextOrientation
        window.orientation = nextOrientation
        window
            .showHUD(
                nextOrientation.isFlippedHorizontal ? L10n.tr("pin.flip.horizontal") : L10n
                    .tr("pin.flip.horizontalRestored")
            )
    }

    func pinWindowDidFlipVertical(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case .image = item.content,
              !item.isThumbnailMode
        else { return }
        let nextOrientation = item.orientation.flippedVertically()
        item.orientation = nextOrientation
        window.orientation = nextOrientation
        window
            .showHUD(
                nextOrientation.isFlippedVertical ? L10n.tr("pin.flip.vertical") : L10n
                    .tr("pin.flip.verticalRestored")
            )
    }

    func pinWindow(_ window: PinWindow, didZoomToScale scale: CGFloat, anchorInGlobal: CGPoint) {
        guard let item = items.first(where: { $0.window === window }), !item.isThumbnailMode else { return }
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
