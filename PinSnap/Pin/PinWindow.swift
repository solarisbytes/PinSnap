import AppKit
import Carbon.HIToolbox

@MainActor
protocol PinWindowActionDelegate: AnyObject {
    func pinWindowDidRequestClose(_ window: PinWindow)
    func pinWindowDidRequestDestroy(_ window: PinWindow)
    func pinWindowDidRequestCopy(_ window: PinWindow)
    func pinWindowDidRequestCopyText(_ window: PinWindow)
    func pinWindowDidRequestBeautifyCode(_ window: PinWindow)
    func pinWindowDidRequestSavePNG(_ window: PinWindow)
    func pinWindowDidRequestQuickSave(_ window: PinWindow)
    func pinWindowDidRequestOCR(_ window: PinWindow)
    func pinWindowDidRequestBarcode(_ window: PinWindow)
    func pinWindowDidRequestToggleThumbnail(_ window: PinWindow)
    func pinWindowDidRequestToggleShadow(_ window: PinWindow)
    func pinWindow(_ window: PinWindow, didChangeCornerRadius radius: CGFloat)
    func pinWindowDidRequestReplaceFromClipboard(_ window: PinWindow)
    func pinWindowDidRequestAnnotate(_ window: PinWindow)
    func pinWindowDidRequestClearWhiteboard(_ window: PinWindow)
    func pinWindow(_ window: PinWindow, didDropFileURLs urls: [URL])
    func pinWindow(_ window: PinWindow, didChangeOpacity opacity: CGFloat)
    func pinWindow(_ window: PinWindow, didToggleMouseTransparent enabled: Bool)
    func pinWindow(_ window: PinWindow, didRotateBy quarterTurnDelta: Int)
    func pinWindowDidFlipHorizontal(_ window: PinWindow)
    func pinWindowDidFlipVertical(_ window: PinWindow)
    func pinWindow(_ window: PinWindow, didZoomToScale scale: CGFloat, anchorInGlobal: CGPoint)
}

final class PinWindow: NSPanel {
    weak var actionDelegate: PinWindowActionDelegate?
    private(set) var contentKind: PinContent
    private(set) var baseSize: CGSize
    private(set) var hasBakedShadow: Bool
    private(set) var hasBakedCornerRadius: Bool
    var isShadowEnabled: Bool {
        didSet {
            guard !isUpdatingContent, isShadowEnabled != oldValue else { return }
            applyVisualEffects()
        }
    }

    var cornerRadius: CGFloat {
        didSet {
            let clamped = PinGeometry.clampedCornerRadius(cornerRadius)
            if cornerRadius != clamped {
                cornerRadius = clamped
                return
            }
            guard !isUpdatingContent, cornerRadius != oldValue else { return }
            applyVisualEffects()
        }
    }

    private var isUpdatingContent = false
    private var lastAppliedCornerRadius: CGFloat = -1

    var isThumbnailMode = false
    var isWhiteboard = false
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

    private var pinContentView: NSView
    private weak var annotationCanvasView: PinAnnotationCanvasView?
    private let hudBadge = PinHUDBadgeView()
    private var hudHideGeneration = 0
    private var hudHideWorkItem: DispatchWorkItem?

    var isAnnotating: Bool { annotationCanvasView != nil }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(
        content: PinContent,
        frame: CGRect,
        baseSize: CGSize,
        hasBakedShadow: Bool = false,
        hasBakedCornerRadius: Bool = false,
        isShadowEnabled: Bool = true,
        cornerRadius: CGFloat = PinGeometry.defaultCornerRadius
    ) {
        contentKind = content
        self.baseSize = baseSize
        self.hasBakedShadow = hasBakedShadow
        self.hasBakedCornerRadius = hasBakedCornerRadius
        self.isShadowEnabled = isShadowEnabled
        self.cornerRadius = PinGeometry.clampedCornerRadius(cornerRadius)
        pinContentView = Self.makeContentView(for: content)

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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let container = PinContainerView(frame: CGRect(origin: .zero, size: frame.size))
        container.windowOwner = self
        pinContentView.frame = container.bounds
        pinContentView.autoresizingMask = [.width, .height]
        container.addSubview(pinContentView)

        hudBadge.isHidden = true
        container.addSubview(hudBadge)
        contentView = container
        applyVisualEffects(invalidatingShadow: false)
        setFrame(frame, display: true)
    }

    private static func makeContentView(for content: PinContent) -> NSView {
        switch content {
        case let .image(cgImage): ImagePinView(image: cgImage)
        case let .color(hex, color): ColorCardPinView(hex: hex, color: color)
        case let .richText(payload): TextCardPinView(richText: payload)
        case let .text(text): TextCardPinView(text: text)
        }
    }

    func updateContent(
        _ content: PinContent,
        baseSize: CGSize,
        hasBakedShadow: Bool,
        hasBakedCornerRadius: Bool = false,
        isShadowEnabled: Bool? = nil,
        cornerRadius: CGFloat? = nil
    ) {
        guard let container = contentView else { return }
        isUpdatingContent = true
        contentKind = content
        self.baseSize = baseSize
        self.hasBakedShadow = hasBakedShadow
        self.hasBakedCornerRadius = hasBakedCornerRadius
        if let isShadowEnabled {
            self.isShadowEnabled = isShadowEnabled
        }
        if let cornerRadius {
            self.cornerRadius = PinGeometry.clampedCornerRadius(cornerRadius)
        }
        isUpdatingContent = false

        let replacement = Self.makeContentView(for: content)
        replacement.frame = container.bounds
        replacement.autoresizingMask = [.width, .height]
        container.addSubview(replacement, positioned: .below, relativeTo: hudBadge)
        pinContentView.removeFromSuperview()
        pinContentView = replacement
        applyVisualEffects(forceInvalidateShadow: true)
    }

    func updateImageOnly(_ image: CGImage, newBaseSize: CGSize) {
        contentKind = .image(image)
        baseSize = newBaseSize
        orientation = .identity
        if let imageView = pinContentView as? ImagePinView {
            imageView.orientation = .identity
            imageView.updateImage(image)
        } else {
            updateContent(
                .image(image),
                baseSize: newBaseSize,
                hasBakedShadow: hasBakedShadow,
                hasBakedCornerRadius: hasBakedCornerRadius
            )
        }
    }

    private func effectiveCornerRadius() -> CGFloat {
        (hasBakedShadow || hasBakedCornerRadius) ? 0 : cornerRadius
    }

    private func applyVisualEffects(
        invalidatingShadow: Bool = true,
        forceInvalidateShadow: Bool = false
    ) {
        let nextHasShadow = !hasBakedShadow && isShadowEnabled
        let shadowChanged = hasShadow != nextHasShadow
        hasShadow = nextHasShadow

        let effective = effectiveCornerRadius()
        let radiusChanged = lastAppliedCornerRadius != effective
        lastAppliedCornerRadius = effective
        if let imageView = pinContentView as? ImagePinView {
            imageView.cornerRadius = effective
        } else if let colorView = pinContentView as? ColorCardPinView {
            colorView.cornerRadius = effective
        } else if let textView = pinContentView as? TextCardPinView {
            textView.cornerRadius = effective
        }

        if invalidatingShadow, forceInvalidateShadow || shadowChanged || (nextHasShadow && radiusChanged) {
            invalidateShadow()
        }
    }

    func beginAnnotation(canvasView: PinAnnotationCanvasView) {
        guard let container = contentView else { return }
        endAnnotation()
        canvasView.frame = container.bounds
        canvasView.autoresizingMask = [.width, .height]
        container.addSubview(canvasView, positioned: .below, relativeTo: hudBadge)
        pinContentView.isHidden = true
        annotationCanvasView = canvasView
    }

    func endAnnotation() {
        guard let canvasView = annotationCanvasView else { return }
        canvasView.removeFromSuperview()
        annotationCanvasView = nil
        pinContentView.isHidden = false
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

    func snapshotImage() -> CGImage? {
        guard let bitmap = pinContentView.bitmapImageRepForCachingDisplay(in: pinContentView.bounds) else {
            return nil
        }
        pinContentView.cacheDisplay(in: pinContentView.bounds, to: bitmap)
        return bitmap.cgImage
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()

        if let canvas = annotationCanvasView {
            if canvas.isEditingText, let textView = firstResponder as? NSTextView {
                return handleTextEditCommand(flags: flags, key: key, textView: textView)
                    || super.performKeyEquivalent(with: event)
            }
            if flags == [.command], key == "z" {
                canvas.performUndo()
                return true
            }
            if flags == [.command, .shift], key == "z" {
                canvas.performRedo()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        if flags == [.command], key == "v" {
            actionDelegate?.pinWindowDidRequestReplaceFromClipboard(self)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if let canvas = annotationCanvasView {
            if !canvas.handleAnnotationKeyEvent(event) { super.keyDown(with: event) }
            return
        }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags.isEmpty else {
            super.keyDown(with: event)
            return
        }
        if !handlePinKeyCode(Int(event.keyCode)) {
            super.keyDown(with: event)
        }
    }

    func handleScroll(with event: NSEvent) {
        guard !isAnnotating else { return }
        let rawDelta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.012 : event.scrollingDeltaY * 0.08
        guard abs(rawDelta) > 0.0001 else { return }

        if event.modifierFlags.contains(.control) {
            let nextOpacity = PinGeometry.clampedOpacity(currentOpacity + rawDelta * 0.6)
            actionDelegate?.pinWindow(self, didChangeOpacity: nextOpacity)
            showHUD("\(Int((nextOpacity * 100).rounded()))%")
        } else if !isThumbnailMode {
            let zoomFactor = exp(rawDelta)
            let proposedScale = PinGeometry.clampedScale(currentScale * zoomFactor)
            let anchorInGlobal = convertPoint(toScreen: event.locationInWindow)
            actionDelegate?.pinWindow(self, didZoomToScale: proposedScale, anchorInGlobal: anchorInGlobal)
            showHUD("\(Int((currentScale * 100).rounded()))%")
        }
    }
}

extension PinWindow {
    private func handleTextEditCommand(flags: NSEvent.ModifierFlags, key: String?, textView: NSTextView) -> Bool {
        guard let key else { return false }
        if flags == [.command, .shift], key == "z" {
            textView.undoManager?.redo()
            return true
        }
        guard flags == [.command] else { return false }
        switch key {
        case "z":
            textView.undoManager?.undo()
            return true
        case "v": textView.paste(nil); return true
        case "c": textView.copy(nil); return true
        case "x": textView.cut(nil); return true
        case "a": textView.selectAll(nil); return true
        default: return false
        }
    }

    private func handlePinKeyCode(_ keyCode: Int) -> Bool {
        switch keyCode {
        case kVK_Escape: actionDelegate?.pinWindowDidRequestClose(self)
        case kVK_Space:
            if case .image = contentKind { actionDelegate?.pinWindowDidRequestAnnotate(self) }
        case kVK_ANSI_T: actionDelegate?.pinWindowDidRequestToggleThumbnail(self)
        case kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4: handleImageTransformKey(keyCode)
        case kVK_ANSI_Minus: decreaseOpacity()
        case kVK_ANSI_Equal: increaseOpacity()
        default: return false
        }
        return true
    }

    private func handleImageTransformKey(_ keyCode: Int) {
        guard case .image = contentKind, !isThumbnailMode else { return }
        switch keyCode {
        case kVK_ANSI_1: actionDelegate?.pinWindow(self, didRotateBy: -1)
        case kVK_ANSI_2: actionDelegate?.pinWindow(self, didRotateBy: 1)
        case kVK_ANSI_3: actionDelegate?.pinWindowDidFlipHorizontal(self)
        case kVK_ANSI_4: actionDelegate?.pinWindowDidFlipVertical(self)
        default: break
        }
    }
}
