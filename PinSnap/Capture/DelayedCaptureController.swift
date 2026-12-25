import AppKit
import Carbon.HIToolbox

enum DelayedCaptureState: Equatable, Sendable {
    case idle
    case countingDown(remaining: Int, total: Int)
}

/// R16 delayed capture controller: the countdown overlay ignores mouse events, does not steal focus, and provides
/// excluded window numbers to the capture service.
@MainActor
final class DelayedCaptureController {
    private(set) var state: DelayedCaptureState = .idle {
        didSet { onStateChanged?(state) }
    }

    var isCountingDown: Bool {
        if case .countingDown = state { return true }
        return false
    }

    var ordersPanelFront = true
    var onStateChanged: ((DelayedCaptureState) -> Void)?
    var registerGlobalEscape: ((@escaping @MainActor () -> Void) -> Bool)?
    var unregisterGlobalEscape: (() -> Void)?
    var sleepSecond: @Sendable () async throws -> Void = {
        try await Task.sleep(for: .seconds(1))
    }

    private var countdownTask: Task<Void, Never>?
    private var localKeyMonitor: Any?
    private let overlayPanel = DelayedCaptureOverlayPanel()
    private var generation: UInt64 = 0

    var overlayWindowNumber: Int? {
        overlayPanel.isVisible && overlayPanel.windowNumber > 0 ? overlayPanel.windowNumber : nil
    }

    @discardableResult
    func start(
        seconds: Int,
        canStart: () -> Bool,
        onComplete: @escaping @MainActor () -> Void
    ) -> Bool {
        guard !isCountingDown, canStart() else { return false }
        let clampedTotal = min(max(seconds, 1), 30)
        generation &+= 1
        let currentGeneration = generation
        state = .countingDown(remaining: clampedTotal, total: clampedTotal)
        showOverlay(remaining: clampedTotal)
        installEscapeHandling()

        countdownTask = Task { [weak self] in
            guard let self else { return }
            var remaining = clampedTotal
            while remaining > 0 {
                do {
                    try await sleepSecond()
                } catch {
                    return
                }
                guard !Task.isCancelled, generation == currentGeneration else { return }
                remaining -= 1
                if remaining > 0 {
                    state = .countingDown(remaining: remaining, total: clampedTotal)
                    updateOverlay(remaining: remaining)
                }
            }
            guard !Task.isCancelled, generation == currentGeneration else { return }
            teardown()
            onComplete()
        }
        return true
    }

    func cancel() {
        guard isCountingDown || countdownTask != nil else { return }
        generation &+= 1
        teardown()
    }

    private func teardown() {
        countdownTask?.cancel()
        countdownTask = nil
        unregisterGlobalEscape?()
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        overlayPanel.orderOut(nil)
        state = .idle
    }

    private func installEscapeHandling() {
        let registeredGlobal = registerGlobalEscape? { [weak self] in
            self?.cancel()
        } ?? false
        guard !registeredGlobal, localKeyMonitor == nil else { return }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Int(event.keyCode) == kVK_Escape {
                self?.cancel()
                return nil
            }
            return event
        }
    }

    private func showOverlay(remaining: Int) {
        updateOverlay(remaining: remaining)
        guard ordersPanelFront else { return }
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            let size = overlayPanel.frame.size
            let origin = CGPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 64)
            overlayPanel.setFrameOrigin(origin)
        }
        overlayPanel.orderFrontRegardless()
    }

    private func updateOverlay(remaining: Int) {
        overlayPanel.update(remaining: remaining)
    }
}

@MainActor
private final class DelayedCaptureOverlayPanel: NSPanel {
    private let badgeView = DelayedCaptureBadgeView()

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 170, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        contentView = badgeView
    }

    func update(remaining: Int) {
        badgeView.remaining = remaining
    }
}

@MainActor
private final class DelayedCaptureBadgeView: NSView {
    var remaining: Int = 3 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        NSColor(white: 0.1, alpha: 0.88).setFill()
        path.fill()
        NSColor(white: 1.0, alpha: 0.18).setStroke()
        path.lineWidth = 1
        path.stroke()

        let title = L10n.format("delay.title", remaining) as NSString
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 18, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let hint = L10n.tr("delay.hint") as NSString
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor(white: 0.85, alpha: 0.9)
        ]
        let titleSize = title.size(withAttributes: titleAttrs)
        let hintSize = hint.size(withAttributes: hintAttrs)
        title.draw(at: CGPoint(x: (bounds.width - titleSize.width) / 2, y: 26), withAttributes: titleAttrs)
        hint.draw(at: CGPoint(x: (bounds.width - hintSize.width) / 2, y: 9), withAttributes: hintAttrs)
    }
}
