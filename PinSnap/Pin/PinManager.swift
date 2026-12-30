import AppKit

@MainActor
final class PinManager: PinWindowActionDelegate {
    static let maxClosedHistoryCount = 10
    static let maxClosedHistoryBytes = 64 * 1024 * 1024

    var items: [PinItem] = []
    var cascadeIndex = 0
    var ordersWindowsFront = true
    var arePinsHidden = false
    private(set) var isPrivacyHidden = false
    var defaultPinShadowEnabled = true
    var defaultPinCornerRadius: CGFloat = PinGeometry.defaultCornerRadius
    var closedPinHistory: [ClosedPinSnapshot] = []
    var closedHistoryBytes = 0
    var activeAnnotationSession: PinAnnotationSession?
    var preferencesStore: CapturePreferencesStore?

    var onCopyImage: ((CGImage, CGSize) -> Void)?
    var onCopyText: ((String) -> Void)?
    var onBeautifyCodeText: ((String) -> Void)?
    var onSaveImage: ((CGImage) -> Void)?
    var onQuickSaveImage: ((CGImage) -> Void)?
    var onOCR: ((CGImage) -> Void)?
    var onBarcode: ((CGImage) -> Void)?
    var onReplaceFromClipboard: ((PinItem) -> Void)?
    var onDropExternalImageFiles: (([URL], PinItem?) -> Void)?
    var onMouseThroughChanged: (() -> Void)?
    var onPinsStateChanged: (() -> Void)?

    init(preferencesStore: CapturePreferencesStore? = nil) {
        self.preferencesStore = preferencesStore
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
        activeAnnotationSession?.toolbarPanel.toolbarView.dismissTransientUI()
        activeAnnotationSession?.repositionToolbar()
    }

    @discardableResult
    func addPin(
        image: CGImage,
        frame: CGRect,
        hasBakedShadow: Bool = false,
        hasBakedCornerRadius: Bool = false,
        cornerRadius: CGFloat? = nil
    ) -> PinItem {
        addPin(
            content: .image(image),
            frame: frame,
            baseSize: frame.size,
            hasBakedShadow: hasBakedShadow,
            hasBakedCornerRadius: hasBakedCornerRadius,
            cornerRadius: cornerRadius
        )
    }

    @discardableResult
    func addPin(
        content: PinContent,
        frame: CGRect,
        baseSize: CGSize,
        hasBakedShadow: Bool = false,
        hasBakedCornerRadius: Bool = false,
        isShadowEnabled: Bool? = nil,
        cornerRadius: CGFloat? = nil
    ) -> PinItem {
        if arePinsHidden {
            showAllPins()
        }
        let resolvedShadow = hasBakedShadow ? false : (isShadowEnabled ?? defaultPinShadowEnabled)
        let resolvedCornerRadius = (hasBakedShadow || hasBakedCornerRadius)
            ? 0
            : PinGeometry.clampedCornerRadius(cornerRadius ?? defaultPinCornerRadius)
        let window = PinWindow(
            content: content,
            frame: frame,
            baseSize: baseSize,
            hasBakedShadow: hasBakedShadow,
            hasBakedCornerRadius: hasBakedCornerRadius,
            isShadowEnabled: resolvedShadow,
            cornerRadius: resolvedCornerRadius
        )
        window.actionDelegate = self
        let item = PinItem(
            content: content,
            window: window,
            baseSize: baseSize,
            hasBakedShadow: hasBakedShadow,
            hasBakedCornerRadius: hasBakedCornerRadius,
            isShadowEnabled: resolvedShadow,
            cornerRadius: resolvedCornerRadius
        )
        items.append(item)
        if ordersWindowsFront, !isPrivacyHidden {
            window.orderFront(nil)
        }
        onPinsStateChanged?()
        return item
    }

    /// Creates a pin from a pasteboard payload, placing it near the center of the screen under the mouse with cascade
    /// offset.
    @discardableResult
    func addClipboardPin(payload: PasteboardPinPayload, on screen: NSScreen) -> PinItem {
        let resolved = resolveContentAndSize(for: payload, on: screen)
        let frame = PinGeometry.cascadeFrame(size: resolved.size, in: screen.visibleFrame, cascadeIndex: cascadeIndex)
        cascadeIndex += 1
        return addPin(content: resolved.content, frame: frame, baseSize: resolved.size)
    }

    func resolveContentAndSize(
        for payload: PasteboardPinPayload,
        on screen: NSScreen
    ) -> (content: PinContent, size: CGSize) {
        let visibleFrame = screen.visibleFrame
        switch payload {
        case let .image(cgImage):
            let size = PinGeometry.initialImagePointSize(
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                screenScale: screen.backingScaleFactor,
                visibleFrame: visibleFrame
            )
            return (.image(cgImage), size)
        case let .color(hex, color):
            return (.color(hex: hex, color: color), CGSize(width: 240, height: 160))
        case let .richText(richPayload):
            return (.richText(richPayload), TextCardPinView.preferredSize(for: richPayload, visibleFrame: visibleFrame))
        case let .text(text):
            return (.text(text), TextCardPinView.preferredSize(for: text, visibleFrame: visibleFrame))
        }
    }

    func closePin(_ item: PinItem, recordForReopen: Bool = true) {
        guard items.contains(where: { $0.id == item.id }) else { return }
        if activeAnnotationSession?.item.id == item.id {
            activeAnnotationSession?.cancel()
        }
        if recordForReopen {
            recordClosedSnapshot(for: item)
        }
        items.removeAll { $0.id == item.id }
        item.window.actionDelegate = nil
        item.window.orderOut(nil)
        item.window.close()
        onPinsStateChanged?()
    }

    func destroyPin(_ item: PinItem) {
        closePin(item, recordForReopen: false)
    }

    /// Orders out pin windows while the screen/session is private without changing the user's hidden preference.
    func hidePinsForPrivacy() {
        guard !isPrivacyHidden else { return }
        isPrivacyHidden = true
        cancelActiveAnnotation()
        for item in items {
            item.window.orderOut(nil)
        }
    }

    /// Restores pins after the private state ends unless the user had hidden them or they were never ordered front.
    func restorePinsAfterPrivacy() {
        guard isPrivacyHidden else { return }
        isPrivacyHidden = false
        guard !arePinsHidden, ordersWindowsFront else { return }
        for item in items {
            item.window.orderFront(nil)
        }
    }

    func closeAll(recordForReopen: Bool = false) {
        cancelActiveAnnotation()
        let current = items
        items.removeAll()
        if recordForReopen {
            for item in current {
                recordClosedSnapshot(for: item)
            }
        }
        for item in current {
            item.window.actionDelegate = nil
            item.window.orderOut(nil)
            item.window.close()
        }
        arePinsHidden = false
        onPinsStateChanged?()
    }

    /// Restores mouse event handling for all pins; returns the number actually restored (idempotent).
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
            onPinsStateChanged?()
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
                if !item.isThumbnailMode, current.width > 0, abs(clamped.width - current.width) > 0.5 {
                    let rawScale = item.scale * (clamped.width / current.width)
                    let nextScale = min(max(rawScale, 0.01), PinGeometry.maxScale)
                    item.scale = nextScale
                    item.window.currentScale = nextScale
                }
                item.window.setFrame(clamped, display: true)
            }
        }
    }

    func exportableImage(for item: PinItem) -> CGImage? {
        switch item.content {
        case let .image(cgImage):
            RenderEngine.renderTransformed(image: cgImage, orientation: item.orientation)
        case .color, .richText, .text:
            item.window.snapshotImage()
        }
    }
}
