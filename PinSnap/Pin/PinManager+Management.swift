import AppKit

extension PinManager {
    var canReopenLastClosedPin: Bool {
        !closedPinHistory.isEmpty
    }

    func clearClosedHistory() {
        closedPinHistory.removeAll()
        closedHistoryBytes = 0
        onPinsStateChanged?()
    }

    func recordClosedSnapshot(for item: PinItem) {
        let snapshot = ClosedPinSnapshot(
            content: item.content,
            frame: item.window.frame,
            baseSize: item.baseSize,
            scale: item.scale,
            opacity: item.opacity,
            isMouseTransparent: item.isMouseTransparent,
            orientation: item.orientation,
            hasBakedShadow: item.hasBakedShadow,
            isShadowEnabled: item.isShadowEnabled,
            isThumbnailMode: item.isThumbnailMode,
            savedPreThumbnailFrame: item.savedPreThumbnailFrame,
            savedPreThumbnailScale: item.savedPreThumbnailScale
        )
        let bytes = snapshot.estimatedByteCount
        guard bytes <= Self.maxClosedHistoryBytes else { return }
        closedPinHistory.append(snapshot)
        closedHistoryBytes += bytes
        while closedPinHistory.count > Self.maxClosedHistoryCount || closedHistoryBytes > Self.maxClosedHistoryBytes {
            let evicted = closedPinHistory.removeFirst()
            closedHistoryBytes = max(0, closedHistoryBytes - evicted.estimatedByteCount)
        }
    }

    @discardableResult
    func reopenLastClosedPin() -> PinItem? {
        guard let snapshot = closedPinHistory.popLast() else { return nil }
        closedHistoryBytes = max(0, closedHistoryBytes - snapshot.estimatedByteCount)
        if arePinsHidden {
            showAllPins()
        }
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        let clampedFrame = visibleFrames.isEmpty
            ? snapshot.frame
            : PinGeometry.clampFrame(snapshot.frame, toVisibleScreens: visibleFrames)
        let item = addPin(
            content: snapshot.content,
            frame: clampedFrame,
            baseSize: snapshot.baseSize,
            hasBakedShadow: snapshot.hasBakedShadow,
            isShadowEnabled: snapshot.isShadowEnabled
        )
        let restoredScale = PinGeometry.scaleAfterClamping(
            baseScale: snapshot.scale,
            originalWidth: snapshot.frame.width,
            newWidth: clampedFrame.width
        )
        item.scale = restoredScale
        item.opacity = snapshot.opacity
        item.orientation = snapshot.orientation
        item.isThumbnailMode = snapshot.isThumbnailMode
        item.savedPreThumbnailFrame = snapshot.savedPreThumbnailFrame
        item.savedPreThumbnailScale = snapshot.savedPreThumbnailScale
        item.window.currentScale = restoredScale
        item.window.currentOpacity = snapshot.opacity
        item.isMouseTransparent = snapshot.isMouseTransparent
        item.window.orientation = snapshot.orientation
        item.window.isThumbnailMode = snapshot.isThumbnailMode
        onPinsStateChanged?()
        return item
    }

    @discardableResult
    func toggleAllPinsVisibility() -> Bool {
        if arePinsHidden {
            showAllPins()
        } else {
            hideAllPins()
        }
        return arePinsHidden
    }

    func hideAllPins() {
        guard !arePinsHidden else { return }
        cancelActiveAnnotation()
        arePinsHidden = true
        for item in items {
            item.window.orderOut(nil)
        }
        onPinsStateChanged?()
    }

    func showAllPins() {
        guard arePinsHidden else { return }
        arePinsHidden = false
        if ordersWindowsFront {
            for item in items {
                item.window.orderFront(nil)
            }
        }
        onPinsStateChanged?()
    }

    func toggleThumbnailMode(for item: PinItem) {
        if activeAnnotationSession?.item.id == item.id {
            cancelActiveAnnotation()
        }
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        if item.isThumbnailMode {
            item.isThumbnailMode = false
            item.window.isThumbnailMode = false
            let restoreFrame = item.savedPreThumbnailFrame ?? item.window.frame
            let clamped = visibleFrames.isEmpty
                ? restoreFrame
                : PinGeometry.clampFrame(restoreFrame, toVisibleScreens: visibleFrames)
            let baseScale = item.savedPreThumbnailScale ?? item.scale
            item.scale = PinGeometry.scaleAfterClamping(
                baseScale: baseScale,
                originalWidth: item.savedPreThumbnailFrame?.width ?? 0,
                newWidth: clamped.width
            )
            item.window.currentScale = item.scale
            item.savedPreThumbnailFrame = nil
            item.savedPreThumbnailScale = nil
            item.window.setFrame(clamped, display: true)
            item.window.showHUD("已恢复原尺寸")
        } else {
            item.savedPreThumbnailFrame = item.window.frame
            item.savedPreThumbnailScale = item.scale
            item.isThumbnailMode = true
            item.window.isThumbnailMode = true
            let thumbFrame = PinGeometry.thumbnailFrame(from: item.window.frame, visibleFrames: visibleFrames)
            item.window.setFrame(thumbFrame, display: true)
            item.window.showHUD("缩略图模式")
        }
    }

    @discardableResult
    func toggleShadow(for item: PinItem) -> Bool {
        guard !item.hasBakedShadow else {
            item.window.showHUD("已含导出阴影")
            return false
        }
        item.isShadowEnabled.toggle()
        item.window.isShadowEnabled = item.isShadowEnabled
        item.window.showHUD(item.isShadowEnabled ? "已开启窗口阴影" : "已关闭窗口阴影")
        return true
    }

    func setDefaultShadowEnabled(_ enabled: Bool, applyToExisting: Bool = false) {
        defaultPinShadowEnabled = enabled
        guard applyToExisting else { return }
        for item in items where !item.hasBakedShadow {
            item.isShadowEnabled = enabled
            item.window.isShadowEnabled = enabled
        }
    }

    func replaceContent(of item: PinItem, with payload: PasteboardPinPayload, on screen: NSScreen) {
        if activeAnnotationSession?.item.id == item.id {
            cancelActiveAnnotation()
        }
        let resolved = resolveContentAndSize(for: payload, on: screen)
        let center = CGPoint(x: item.window.frame.midX, y: item.window.frame.midY)
        let rawFrame = CGRect(
            x: center.x - resolved.size.width / 2,
            y: center.y - resolved.size.height / 2,
            width: resolved.size.width,
            height: resolved.size.height
        )
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        let finalFrame = visibleFrames.isEmpty
            ? rawFrame
            : PinGeometry.clampFrame(rawFrame, toVisibleScreens: visibleFrames)

        item.content = resolved.content
        item.baseSize = resolved.size
        item.scale = 1.0
        item.orientation = .identity
        item.hasBakedShadow = false
        item.isThumbnailMode = false
        item.savedPreThumbnailFrame = nil
        item.savedPreThumbnailScale = nil
        item.isShadowEnabled = defaultPinShadowEnabled

        item.window.orientation = .identity
        item.window.currentScale = 1.0
        item.window.isThumbnailMode = false
        item.window.isShadowEnabled = defaultPinShadowEnabled
        item.window.updateContent(resolved.content, baseSize: resolved.size, hasBakedShadow: false)
        item.window.setFrame(finalFrame, display: true)
        item.window.showHUD("已替换贴图内容")
        onPinsStateChanged?()
    }

    @discardableResult
    func beginAnnotation(for item: PinItem) -> Bool {
        guard case .image = item.content else { return false }
        if item.isThumbnailMode {
            toggleThumbnailMode(for: item)
        }
        if activeAnnotationSession?.item.id == item.id {
            return true
        }
        cancelActiveAnnotation()
        guard let session = PinAnnotationSession(
            item: item,
            preferencesStore: preferencesStore,
            ordersWindowsFront: ordersWindowsFront
        ) else { return false }

        session.onConfirm = { [weak self, weak item] bakedImage in
            guard let self else { return }
            activeAnnotationSession = nil
            guard let item, items.contains(where: { $0.id == item.id }) else { return }
            let rotatedBase = PinGeometry.rotatedSize(baseSize: item.baseSize, quarterTurns: item.rotationQuarterTurns)
            item.content = .image(bakedImage)
            item.baseSize = rotatedBase
            item.orientation = .identity
            item.window.updateImageOnly(bakedImage, newBaseSize: rotatedBase)
            item.window.showHUD("已应用标注")
        }
        session.onCancel = { [weak self] in
            self?.activeAnnotationSession = nil
        }
        activeAnnotationSession = session
        session.start()
        return true
    }

    func cancelActiveAnnotation() {
        activeAnnotationSession?.cancel()
        activeAnnotationSession = nil
    }

    // MARK: - PinWindowActionDelegate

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

    func pinWindowDidRequestSavePNG(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              let image = exportableImage(for: item)
        else { return }
        if let onSaveImage {
            onSaveImage(image)
        } else {
            onSavePNG?(image)
        }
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
            item.window.showHUD("方向转换失败，请重试")
            return
        }
        onOCR?(rendered)
    }

    func pinWindowDidRequestBarcode(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case let .image(cgImage) = item.content
        else { return }
        guard let rendered = RenderEngine.renderTransformed(image: cgImage, orientation: item.orientation) else {
            item.window.showHUD("方向转换失败，请重试")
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

    func pinWindowDidRequestReplaceFromClipboard(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        onReplaceFromClipboard?(item)
    }

    func pinWindowDidRequestAnnotate(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }) else { return }
        beginAnnotation(for: item)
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
        window.showHUD(nextOrientation.isFlippedHorizontal ? "水平翻转" : "恢复水平方向")
    }

    func pinWindowDidFlipVertical(_ window: PinWindow) {
        guard let item = items.first(where: { $0.window === window }),
              case .image = item.content,
              !item.isThumbnailMode
        else { return }
        let nextOrientation = item.orientation.flippedVertically()
        item.orientation = nextOrientation
        window.orientation = nextOrientation
        window.showHUD(nextOrientation.isFlippedVertical ? "垂直翻转" : "恢复垂直方向")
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
