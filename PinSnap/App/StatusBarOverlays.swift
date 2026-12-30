import AppKit

struct StatusMenuState {
    var shortcuts: [HotKeyAction: HotKeyShortcut]
    var permissionGranted: Bool
    var hasActiveSession: Bool
    var isOCRInProgress: Bool = false
    var mouseTransparentCount: Int = 0
    var pinCount: Int = 0
    var arePinsHidden: Bool = false
    var canReopenClosedPin: Bool = false
    var hasClipboardTextForCodeCard: Bool = false
    var isDelayedCaptureCountingDown: Bool = false
    var delayedCaptureSeconds: Int = 3
    var magnifierEnabled: Bool = true
    var windowSnappingEnabled: Bool = false
    var copyAsFileEnabled: Bool = false
    var autoCheckUpdatesEnabled: Bool = true
    var isCheckingUpdate: Bool = false
    var isUpdateInstalling: Bool = false
    var currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    var availableUpdateVersion: String?
    var isRecordingActive: Bool = false
    var recordingShowsCursor: Bool = true
    var canExportLastRecordingGIF: Bool = false
    var isGIFExporting: Bool = false
}

@MainActor
final class StatusBarDropTargetView: NSView {
    var onDropFileURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func mouseDown(with event: NSEvent) {
        superview?.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        superview?.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        superview?.rightMouseDown(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]
        return (urls?.isEmpty == false) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else {
            return false
        }
        onDropFileURLs?(urls)
        return true
    }
}

@MainActor
private final class StatusToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class StatusToastView: NSView {
    var message: String = "" {
        didSet { needsDisplay = true }
    }

    private let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor.white
    ]

    override var fittingSize: CGSize {
        let size = (message as NSString).size(withAttributes: attributes)
        return CGSize(width: ceil(size.width) + 32, height: ceil(size.height) + 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSColor(white: 0.1, alpha: 0.88).setFill()
        path.fill()
        NSColor(white: 1.0, alpha: 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()

        let text = message as NSString
        let size = text.size(withAttributes: attributes)
        let origin = CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        text.draw(at: origin, withAttributes: attributes)
    }
}

@MainActor
final class StatusToastController {
    private let panel: StatusToastPanel
    private let toastView = StatusToastView()
    private var generation: UInt64 = 0
    var onWindowVisibilityChanged: (() -> Void)?

    var windowNumber: Int? {
        panel.isVisible && panel.windowNumber > 0 ? panel.windowNumber : nil
    }

    init() {
        panel = StatusToastPanel(
            contentRect: CGRect(origin: .zero, size: CGSize(width: 120, height: 36)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        FloatingWindowSupport.applyOverlayChrome(to: panel, hasShadow: true, ignoresMouseEvents: true)
        panel.contentView = toastView
    }

    func show(_ message: String, duration: TimeInterval? = 1.8) {
        guard let screen = currentScreen() else { return }
        toastView.message = message
        let size = toastView.fittingSize
        let visibleFrame = screen.visibleFrame
        let origin = CGPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.maxY - size.height - 28
        )
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        toastView.frame = CGRect(origin: .zero, size: size)
        // Cancel any in-flight fade-out animation before showing so a rapid re-show cannot be pushed back to alpha 0.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        onWindowVisibilityChanged?()

        generation &+= 1
        guard let duration else { return }
        let currentGeneration = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, generation == currentGeneration else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == currentGeneration else { return }
                    self.panel.orderOut(nil)
                    self.onWindowVisibilityChanged?()
                }
            }
        }
    }

    func hide() {
        generation &+= 1
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        onWindowVisibilityChanged?()
    }

    private func currentScreen() -> NSScreen? {
        ScreenLocator.screenAtMouse()
    }
}

extension StatusBarController {
    func showTransientStatusTooltip(_ message: String) {
        if let button = statusItem.button {
            tooltipResetWorkItem?.cancel()
            button.toolTip = message
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                statusItem.button?.toolTip = persistentToolTip ?? baseToolTip
                tooltipResetWorkItem = nil
            }
            tooltipResetWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: workItem)
        }
        toastController.show(message)
    }

    func showPersistentStatusTooltip(_ message: String) {
        persistentToolTip = message
        if let button = statusItem.button {
            tooltipResetWorkItem?.cancel()
            tooltipResetWorkItem = nil
            button.toolTip = message
        }
        toastController.show(message, duration: nil)
    }

    func hideStatusTooltip() {
        persistentToolTip = nil
        tooltipResetWorkItem?.cancel()
        tooltipResetWorkItem = nil
        statusItem.button?.toolTip = baseToolTip
        toastController.hide()
    }
}
