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
            hasBakedCornerRadius: item.hasBakedCornerRadius,
            isShadowEnabled: item.isShadowEnabled,
            cornerRadius: item.cornerRadius,
            isThumbnailMode: item.isThumbnailMode,
            savedPreThumbnailFrame: item.savedPreThumbnailFrame,
            savedPreThumbnailScale: item.savedPreThumbnailScale,
            whiteboardBackgroundColor: item.whiteboardBackgroundColor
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
            hasBakedCornerRadius: snapshot.hasBakedCornerRadius,
            isShadowEnabled: snapshot.isShadowEnabled,
            cornerRadius: snapshot.cornerRadius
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
        item.whiteboardBackgroundColor = snapshot.whiteboardBackgroundColor
        item.window.currentScale = restoredScale
        item.window.currentOpacity = snapshot.opacity
        item.isMouseTransparent = snapshot.isMouseTransparent
        item.window.orientation = snapshot.orientation
        item.window.isThumbnailMode = snapshot.isThumbnailMode
        item.window.isWhiteboard = snapshot.whiteboardBackgroundColor != nil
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
        if ordersWindowsFront, !isPrivacyHidden {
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
            item.window.showHUD(L10n.tr("pin.thumbnail.restored"))
        } else {
            item.savedPreThumbnailFrame = item.window.frame
            item.savedPreThumbnailScale = item.scale
            item.isThumbnailMode = true
            item.window.isThumbnailMode = true
            let thumbFrame = PinGeometry.thumbnailFrame(from: item.window.frame, visibleFrames: visibleFrames)
            item.window.setFrame(thumbFrame, display: true)
            item.window.showHUD(L10n.tr("pin.thumbnail.mode"))
        }
    }

    @discardableResult
    func toggleShadow(for item: PinItem) -> Bool {
        guard !item.hasBakedShadow else {
            item.window.showHUD(L10n.tr("pin.shadow.baked"))
            return false
        }
        item.isShadowEnabled.toggle()
        item.window.isShadowEnabled = item.isShadowEnabled
        item.window.showHUD(item.isShadowEnabled ? L10n.tr("pin.shadow.on") : L10n.tr("pin.shadow.off"))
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

    @discardableResult
    func setCornerRadius(_ radius: CGFloat, for item: PinItem) -> Bool {
        guard !item.hasBakedShadow, !item.hasBakedCornerRadius else {
            item.window.showHUD(L10n.tr("pin.cornerRadius.baked"))
            return false
        }
        let clamped = PinGeometry.clampedCornerRadius(radius)
        item.cornerRadius = clamped
        item.window.cornerRadius = clamped
        let roundedInt = Int(clamped.rounded())
        if roundedInt <= 0 {
            item.window.showHUD(L10n.tr("pin.cornerRadius.off"))
        } else {
            item.window.showHUD(L10n.format("pin.cornerRadius.set", roundedInt))
        }
        return true
    }

    func setDefaultCornerRadius(_ radius: CGFloat, applyToExisting: Bool = false) {
        let clamped = PinGeometry.clampedCornerRadius(radius)
        defaultPinCornerRadius = clamped
        guard applyToExisting else { return }
        for item in items where !item.hasBakedShadow && !item.hasBakedCornerRadius {
            item.cornerRadius = clamped
            item.window.cornerRadius = clamped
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
        item.hasBakedCornerRadius = false
        item.isThumbnailMode = false
        item.savedPreThumbnailFrame = nil
        item.savedPreThumbnailScale = nil
        item.whiteboardBackgroundColor = nil
        item.isShadowEnabled = defaultPinShadowEnabled
        item.cornerRadius = defaultPinCornerRadius

        item.window.orientation = .identity
        item.window.currentScale = 1.0
        item.window.isThumbnailMode = false
        item.window.isWhiteboard = false
        item.window.updateContent(
            resolved.content,
            baseSize: resolved.size,
            hasBakedShadow: false,
            hasBakedCornerRadius: false,
            isShadowEnabled: defaultPinShadowEnabled,
            cornerRadius: defaultPinCornerRadius
        )
        item.window.setFrame(finalFrame, display: true)
        item.window.showHUD(L10n.tr("pin.content.replaced"))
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
            item.window.showHUD(L10n.tr("pin.annotation.applied"))
        }
        session.onCancel = { [weak self] in
            self?.activeAnnotationSession = nil
        }
        activeAnnotationSession = session
        session.start()
        return true
    }

    @discardableResult
    func addWhiteboardPin(
        preferences: WhiteboardPreferences = .default,
        on screen: NSScreen,
        autoStartAnnotation: Bool = true
    ) -> PinItem? {
        let size = CGSize(width: preferences.clampedWidth, height: preferences.clampedHeight)
        let background = preferences.resolvedBackgroundColor
        guard let image = WhiteboardFactory.makeBlankImage(
            size: size,
            scale: screen.backingScaleFactor,
            backgroundColor: background
        ) else { return nil }
        let visibleSize = screen.visibleFrame.size
        let fitScale = min(
            1,
            max(0.05, visibleSize.width * 0.85 / size.width),
            max(0.05, visibleSize.height * 0.85 / size.height)
        )
        let frameSize = CGSize(width: size.width * fitScale, height: size.height * fitScale)
        let frame = PinGeometry.cascadeFrame(size: frameSize, in: screen.visibleFrame, cascadeIndex: cascadeIndex)
        cascadeIndex += 1
        let item = addPin(content: .image(image), frame: frame, baseSize: size, hasBakedShadow: false)
        item.scale = fitScale
        item.window.currentScale = fitScale
        item.whiteboardBackgroundColor = background
        item.window.isWhiteboard = true
        if autoStartAnnotation {
            beginAnnotation(for: item)
        }
        return item
    }

    @discardableResult
    func clearWhiteboard(for item: PinItem) -> Bool {
        guard let background = item.whiteboardBackgroundColor else { return false }
        if activeAnnotationSession?.item.id == item.id {
            cancelActiveAnnotation()
        }
        if item.isThumbnailMode {
            toggleThumbnailMode(for: item)
        }
        let scale = item.window.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0
        guard let blank = WhiteboardFactory.makeBlankImage(
            size: item.baseSize,
            scale: scale,
            backgroundColor: background
        ) else { return false }
        item.content = .image(blank)
        item.orientation = .identity
        item.window.updateImageOnly(blank, newBaseSize: item.baseSize)
        let currentFrame = item.window.frame
        let restoredSize = CGSize(
            width: item.baseSize.width * item.scale,
            height: item.baseSize.height * item.scale
        )
        let restoredFrame = CGRect(
            x: currentFrame.midX - restoredSize.width / 2,
            y: currentFrame.midY - restoredSize.height / 2,
            width: restoredSize.width,
            height: restoredSize.height
        )
        item.window.currentScale = item.scale
        item.window.setFrame(restoredFrame, display: true)
        item.window.showHUD(L10n.tr("whiteboard.cleared"))
        return true
    }

    func cancelActiveAnnotation() {
        activeAnnotationSession?.cancel()
        activeAnnotationSession = nil
    }
}
