import AppKit
import OSLog

enum UpdatePromptPresentation {
    case updateAvailable(ValidatedReleaseUpdate)
    case upToDate(version: String)
    case requiresNewerSystem(version: String, minimumSystem: String)
    case failed(message: String)
}

/// Non-modal update prompt window: activates only when explicitly triggered by the user; does not use NSAlert.runModal.
@MainActor
final class UpdatePromptWindowController: NSWindowController, NSWindowDelegate {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "Update"
    )

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private let notesScrollView = NSTextView.scrollableTextView()
    private let actionButton = NSButton(title: "", target: nil, action: nil)
    private let releasePageButton = NSButton(title: L10n.tr("update.prompt.releasePage"), target: nil, action: nil)
    private let closeButton = NSButton(title: L10n.tr("update.prompt.remindLater"), target: nil, action: nil)

    private var activeUpdate: ValidatedReleaseUpdate?
    private var currentReleaseNotesURL: URL?
    private var fallbackDownloadURL: URL?
    private var retryHandler: (() -> Void)?
    private var installRetryHandler: (() -> Void)?
    private let installHandler: ((ValidatedReleaseUpdate) -> Void)?
    private var isInstalling = false
    var onCancelInstall: ((Bool) -> Void)?

    init(installHandler: ((ValidatedReleaseUpdate) -> Void)? = nil) {
        self.installHandler = installHandler
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("update.prompt.windowTitle")
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        super.init(window: window)
        window.delegate = self
        setupContent(in: window)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func present(_ presentation: UpdatePromptPresentation, retryHandler: (() -> Void)? = nil) {
        self.retryHandler = retryHandler
        activeUpdate = nil
        currentReleaseNotesURL = nil
        fallbackDownloadURL = nil
        installRetryHandler = nil
        isInstalling = false
        actionButton.isHidden = false
        actionButton.isEnabled = true
        releasePageButton.isHidden = true
        releasePageButton.title = L10n.tr("update.prompt.releasePage")
        closeButton.isEnabled = true
        notesScrollView.isHidden = true
        updateProgressIndicator(nil)
        closeButton.title = L10n.tr("update.prompt.close")

        switch presentation {
        case let .updateAvailable(update):
            titleLabel.stringValue = L10n.format("update.prompt.availableTitle", update.displayVersion)
            detailLabel.stringValue = L10n.format("update.prompt.availableDetail", currentVersionText())
            actionButton.title = L10n.tr("update.prompt.install")
            releasePageButton.isHidden = false
            closeButton.title = L10n.tr("update.prompt.remindLater")
            activeUpdate = update
            currentReleaseNotesURL = update.releaseNotesURL
            if !update.notes.isEmpty {
                notesScrollView.isHidden = false
                (notesScrollView.documentView as? NSTextView)?.string = update.notes
            }
        case let .upToDate(version):
            titleLabel.stringValue = L10n.tr("update.prompt.upToDateTitle")
            detailLabel.stringValue = L10n.format("update.prompt.upToDateDetail", version)
            actionButton.isHidden = true
            closeButton.title = L10n.tr("alert.ok")
        case let .requiresNewerSystem(version, minimumSystem):
            titleLabel.stringValue = L10n.tr("update.prompt.requiresNewerTitle")
            detailLabel.stringValue = L10n.format("update.prompt.requiresNewerDetail", version, minimumSystem)
            actionButton.isHidden = true
            closeButton.title = L10n.tr("alert.ok")
        case let .failed(message):
            titleLabel.stringValue = L10n.tr("update.prompt.failedTitle")
            detailLabel.stringValue = message
            actionButton.title = L10n.tr("update.prompt.retry")
            actionButton.isEnabled = retryHandler != nil
        }

        showWindowAndActivate()
    }

    func presentInstalling(
        update: ValidatedReleaseUpdate,
        status: String,
        progress: UpdateDownloadProgress? = nil,
        canCancel: Bool = true
    ) {
        isInstalling = canCancel
        installRetryHandler = nil
        fallbackDownloadURL = nil
        titleLabel.stringValue = L10n.format("update.prompt.installingTitle", update.displayVersion)
        detailLabel.stringValue = status
        updateProgressIndicator(progress)
        actionButton.isHidden = true
        releasePageButton.isHidden = true
        closeButton.title = canCancel ? L10n.tr("alert.cancel") : L10n.tr("update.prompt.pleaseWait")
        closeButton.isEnabled = canCancel
    }

    func presentRestarting(version: String) {
        isInstalling = false
        updateProgressIndicator(nil)
        titleLabel.stringValue = L10n.tr("update.prompt.restartingTitle")
        detailLabel.stringValue = L10n.format("update.prompt.restartingDetail", version)
        actionButton.isHidden = true
        releasePageButton.isHidden = true
        closeButton.title = L10n.tr("update.prompt.pleaseWait")
        closeButton.isEnabled = false
    }

    func presentInstallFailure(
        message: String,
        update: ValidatedReleaseUpdate,
        retryHandler: @escaping () -> Void
    ) {
        isInstalling = false
        updateProgressIndicator(nil)
        activeUpdate = update
        installRetryHandler = retryHandler
        currentReleaseNotesURL = update.releaseNotesURL
        fallbackDownloadURL = update.downloadURL
        titleLabel.stringValue = L10n.tr("update.prompt.installFailedTitle")
        detailLabel.stringValue = message + L10n.tr("update.prompt.installFailedDetail")
        actionButton.title = L10n.tr("update.prompt.retryInstall")
        actionButton.isEnabled = true
        actionButton.isHidden = false
        releasePageButton.title = L10n.tr("update.prompt.browserDownload")
        releasePageButton.isHidden = false
        closeButton.title = L10n.tr("update.prompt.close")
        closeButton.isEnabled = true
        showWindowAndActivate()
    }

    func presentRollbackRestored(message: String) {
        isInstalling = false
        retryHandler = nil
        installRetryHandler = nil
        activeUpdate = nil
        fallbackDownloadURL = nil
        currentReleaseNotesURL = nil
        updateProgressIndicator(nil)
        titleLabel.stringValue = L10n.tr("update.quarantine.cancelledTitle")
        detailLabel.stringValue = message
        actionButton.isHidden = true
        releasePageButton.isHidden = true
        closeButton.title = L10n.tr("update.prompt.close")
        closeButton.isEnabled = true
        showWindowAndActivate()
    }

    private func showWindowAndActivate() {
        guard let window else { return }
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_: Notification) {
        if isInstalling {
            isInstalling = false
            onCancelInstall?(false)
        }
    }

    private func currentVersionText() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? L10n
            .tr("update.prompt.unknownVersion")
    }

    private func setupContent(in window: NSWindow) {
        guard let contentView = window.contentView else { return }

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.isHidden = true
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false

        notesScrollView.translatesAutoresizingMaskIntoConstraints = false
        if let textView = notesScrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.font = .systemFont(ofSize: 11)
        }

        configureButton(actionButton, action: #selector(actionClicked))
        configureButton(releasePageButton, action: #selector(releasePageClicked))
        configureButton(closeButton, action: #selector(closeClicked))
        actionButton.bezelColor = .controlAccentColor

        let buttonsRow = NSStackView(views: [NSView(), releasePageButton, actionButton, closeButton])
        buttonsRow.orientation = .horizontal
        buttonsRow.alignment = .centerY
        buttonsRow.spacing = 8

        let stack = NSStackView(views: [titleLabel, detailLabel, progressIndicator, notesScrollView, buttonsRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let notesHeight = notesScrollView.heightAnchor.constraint(equalToConstant: 120)
        notesHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
            progressIndicator.heightAnchor.constraint(equalToConstant: 12),
            progressIndicator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            notesHeight,
            notesScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 72),
            notesScrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttonsRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func updateProgressIndicator(_ progress: UpdateDownloadProgress?) {
        guard let progress else {
            progressIndicator.stopAnimation(nil)
            progressIndicator.isHidden = true
            return
        }
        progressIndicator.isHidden = false
        if let fraction = progress.fractionCompleted {
            progressIndicator.stopAnimation(nil)
            progressIndicator.isIndeterminate = false
            progressIndicator.doubleValue = fraction
        } else {
            progressIndicator.isIndeterminate = true
            progressIndicator.startAnimation(nil)
        }
    }

    private func configureButton(_ button: NSButton, action: Selector) {
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 12)
    }

    @objc
    private func actionClicked() {
        guard !isInstalling else { return }
        if let installRetryHandler {
            self.installRetryHandler = nil
            installRetryHandler()
            return
        }
        if activeUpdate == nil, let retryHandler {
            window?.close()
            retryHandler()
            return
        }
        guard let activeUpdate else { return }
        if let installHandler {
            installHandler(activeUpdate)
        } else {
            openInBrowser(activeUpdate.downloadURL)
        }
    }

    @objc
    private func releasePageClicked() {
        if let fallbackDownloadURL {
            openInBrowser(fallbackDownloadURL)
        } else if let currentReleaseNotesURL {
            openInBrowser(currentReleaseNotesURL)
        }
    }

    @objc
    private func closeClicked() {
        if isInstalling {
            isInstalling = false
            if let onCancelInstall {
                onCancelInstall(true)
            } else {
                window?.close()
            }
        } else {
            window?.close()
        }
    }

    private func openInBrowser(_ url: URL) {
        if !NSWorkspace.shared.open(url) {
            logger.error("Unable to open update link")
            detailLabel.stringValue = L10n.tr("update.prompt.browserOpenFailed")
        }
    }
}
