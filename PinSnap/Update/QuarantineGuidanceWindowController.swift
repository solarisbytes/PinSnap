import AppKit
import Foundation

/// Non-modal guidance window kept open while the user approves in System Settings or Terminal. Only Continue,
/// Rollback, window close, or explicit termination dismissal resolves the continuation.
@MainActor
final class QuarantineGuidanceWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let commandTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 572, height: 88))
    private let continueButton: NSButton
    private let settingsButton: NSButton
    private let rollbackButton: NSButton

    private var continuation: CheckedContinuation<Bool, Never>?
    private var openSystemSettingsAction: (@MainActor () -> Void)?

    override init() {
        continueButton = NSButton(title: "", target: nil, action: nil)
        settingsButton = NSButton(title: "", target: nil, action: nil)
        rollbackButton = NSButton(title: "", target: nil, action: nil)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = L10n.tr("update.quarantine.title")
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.delegate = self
        setupContent(in: window)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func present(
        command: String,
        onOpenSystemSettings: @escaping @MainActor () -> Void
    ) async -> Bool {
        guard continuation == nil else { return false }
        openSystemSettingsAction = onOpenSystemSettings
        messageLabel.stringValue = L10n.tr("update.quarantine.message")
        hintLabel.stringValue = L10n.tr("update.quarantine.hint")
        commandTextView.string = command
        window.title = L10n.tr("update.quarantine.title")
        continueButton.title = L10n.tr("update.quarantine.continue")
        settingsButton.title = L10n.tr("update.quarantine.openSettings")
        rollbackButton.title = L10n.tr("update.quarantine.rollback")

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            if !window.isVisible { window.center() }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func dismissAndCancel() {
        finish(false)
    }

    func windowWillClose(_: Notification) {
        finish(false)
    }

    private func finish(_ result: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        openSystemSettingsAction = nil
        window.close()
        continuation.resume(returning: result)
    }

    private func makeCommandScrollView() -> NSScrollView {
        commandTextView.isEditable = false
        commandTextView.isSelectable = true
        commandTextView.isRichText = false
        commandTextView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        commandTextView.textContainerInset = NSSize(width: 6, height: 6)
        commandTextView.minSize = NSSize(width: 0, height: 0)
        commandTextView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        commandTextView.isVerticallyResizable = true
        commandTextView.isHorizontallyResizable = false
        commandTextView.autoresizingMask = [.width]
        commandTextView.textContainer?.widthTracksTextView = true
        commandTextView.textContainer?.containerSize = NSSize(width: 588, height: CGFloat.greatestFiniteMagnitude)
        commandTextView.frame = NSRect(x: 0, y: 0, width: 588, height: 90)

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = commandTextView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.borderType = .bezelBorder
        return scrollView
    }

    private func setupContent(in window: NSWindow) {
        guard let contentView = window.contentView else { return }
        let titleLabel = NSTextField(labelWithString: L10n.tr("update.quarantine.title"))
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)

        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.maximumNumberOfLines = 0
        messageLabel.lineBreakMode = .byWordWrapping

        let scrollView = makeCommandScrollView()

        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.maximumNumberOfLines = 0
        hintLabel.lineBreakMode = .byWordWrapping

        for (button, action) in [
            (continueButton, #selector(continueClicked)),
            (settingsButton, #selector(openSettingsClicked)),
            (rollbackButton, #selector(rollbackClicked))
        ] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12)
        }
        continueButton.keyEquivalent = "\r"
        continueButton.bezelColor = .controlAccentColor

        let buttonsRow = NSStackView(views: [settingsButton, rollbackButton, NSView(), continueButton])
        buttonsRow.orientation = .horizontal
        buttonsRow.alignment = .centerY
        buttonsRow.spacing = 10

        let stack = NSStackView(views: [titleLabel, messageLabel, scrollView, hintLabel, buttonsRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let scrollHeight = scrollView.heightAnchor.constraint(equalToConstant: 90)
        scrollHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
            scrollHeight,
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 60),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hintLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttonsRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    @objc
    private func continueClicked() {
        finish(true)
    }

    @objc
    private func openSettingsClicked() {
        openSystemSettingsAction?()
    }

    @objc
    private func rollbackClicked() {
        finish(false)
    }
}
