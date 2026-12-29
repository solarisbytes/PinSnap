import AppKit

enum RecordingHUDPlacement {
    static func borderFrame(regionGlobalRect: CGRect) -> CGRect {
        regionGlobalRect.standardized
    }

    static func hudFrame(
        size: CGSize,
        regionGlobalRect: CGRect,
        visibleFrame: CGRect,
        gap: CGFloat = 12,
        margin: CGFloat = 8
    ) -> CGRect {
        let maxWidth = max(1, visibleFrame.width - margin * 2)
        let clampedSize = CGSize(
            width: min(size.width, maxWidth),
            height: min(size.height, max(1, visibleFrame.height - margin * 2))
        )
        let belowY = regionGlobalRect.minY - clampedSize.height - gap
        let aboveY = regionGlobalRect.maxY + gap

        let preferredY: CGFloat = if belowY >= visibleFrame.minY + margin {
            belowY
        } else if aboveY + clampedSize.height <= visibleFrame.maxY - margin {
            aboveY
        } else {
            visibleFrame.minY + margin
        }

        let rawX = regionGlobalRect.midX - clampedSize.width / 2
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - margin - clampedSize.width)
        return CGRect(
            x: min(max(rawX, minX), maxX),
            y: min(
                max(preferredY, visibleFrame.minY + margin),
                max(visibleFrame.minY + margin, visibleFrame.maxY - margin - clampedSize.height)
            ),
            width: clampedSize.width,
            height: clampedSize.height
        )
    }

    static func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}

@MainActor
protocol RecordingHUDControlling: AnyObject {
    var windowNumbers: [Int] { get }
    func show(
        regionGlobalRect: CGRect,
        visibleFrame: CGRect,
        onStop: @escaping @MainActor () -> Void,
        onCancel: @escaping @MainActor () -> Void
    )
    func update(elapsed: TimeInterval, isWarning: Bool, isPreparing: Bool)
    func surface()
    func dismiss()
}

private final class RecordingBorderRingView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 3
        NSColor.systemRed.setStroke()
        path.stroke()
    }
}

private final class RecordingControlPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Visible recording indicator: click-through red border plus non-activating draggable HUD. Both windows use
/// `sharingType = .none` so local visibility never leaks them into ScreenCaptureKit output.
@MainActor
final class RecordingHUDController: RecordingHUDControlling {
    private(set) var borderWindow: NSWindow?
    private(set) var panel: NSPanel?

    private let timerLabel = NSTextField(labelWithString: "00:00")
    private let stopButton = NSButton()
    private let cancelButton = NSButton()
    private var onStop: (@MainActor () -> Void)?
    private var onCancel: (@MainActor () -> Void)?

    var windowNumbers: [Int] {
        [borderWindow?.windowNumber, panel?.windowNumber].compactMap { number in
            guard let number, number > 0 else { return nil }
            return number
        }
    }

    func show(
        regionGlobalRect: CGRect,
        visibleFrame: CGRect,
        onStop: @escaping @MainActor () -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        dismiss()
        self.onStop = onStop
        self.onCancel = onCancel

        let borderFrame = RecordingHUDPlacement.borderFrame(regionGlobalRect: regionGlobalRect)
        let border = NSWindow(
            contentRect: borderFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        FloatingWindowSupport.applyOverlayChrome(
            to: border,
            level: .floating,
            hasShadow: false,
            ignoresMouseEvents: true
        )
        border.sharingType = .none
        border.contentView = RecordingBorderRingView(frame: CGRect(origin: .zero, size: borderFrame.size))
        borderWindow = border

        let hudSize = CGSize(width: 236, height: 44)
        let hudPanel = RecordingControlPanel(
            contentRect: CGRect(origin: .zero, size: hudSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        FloatingWindowSupport.configureTransparentBorderlessPanel(hudPanel, level: .floating, hasShadow: true)
        hudPanel.sharingType = .none
        hudPanel.isMovableByWindowBackground = true
        hudPanel.contentView = makeHUDContent(size: hudSize)
        hudPanel.setFrame(
            RecordingHUDPlacement.hudFrame(
                size: hudSize,
                regionGlobalRect: regionGlobalRect,
                visibleFrame: visibleFrame
            ),
            display: true
        )
        panel = hudPanel

        update(elapsed: 0, isWarning: false, isPreparing: true)
        border.orderFrontRegardless()
        hudPanel.orderFrontRegardless()
    }

    func update(elapsed: TimeInterval, isWarning: Bool, isPreparing: Bool) {
        timerLabel.stringValue = RecordingHUDPlacement.formatElapsed(elapsed)
        timerLabel.textColor = isWarning ? .systemOrange : .white
        timerLabel.toolTip = isPreparing ? L10n.tr("record.hud.preparing") : nil
        stopButton.isEnabled = true
    }

    func surface() {
        borderWindow?.orderFrontRegardless()
        guard let panel else { return }
        panel.orderFrontRegardless()
        panel.alphaValue = 0.55
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            panel.animator().alphaValue = 1
        }
    }

    func dismiss() {
        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        onStop = nil
        onCancel = nil
    }

    private func makeHUDContent(size: CGSize) -> NSView {
        let content = NSView(frame: CGRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.cornerRadius = 10
        content.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.94).cgColor
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.8).cgColor

        timerLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        timerLabel.textColor = .white
        timerLabel.translatesAutoresizingMaskIntoConstraints = false

        configure(button: stopButton, title: L10n.tr("record.hud.stop"), action: #selector(stopClicked))
        configure(button: cancelButton, title: L10n.tr("record.hud.cancel"), action: #selector(cancelClicked))

        for subview in [timerLabel, stopButton, cancelButton] {
            content.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            timerLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            timerLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            timerLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 54),

            cancelButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            cancelButton.centerYAnchor.constraint(equalTo: content.centerYAnchor),

            stopButton.trailingAnchor.constraint(equalTo: cancelButton.leadingAnchor, constant: -6),
            stopButton.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        return content
    }

    private func configure(button: NSButton, title: String, action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    @objc
    private func stopClicked() { onStop?() }

    @objc
    private func cancelClicked() { onCancel?() }
}
