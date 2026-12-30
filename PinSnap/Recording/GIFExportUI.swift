import AppKit

@MainActor
protocol GIFExportProgressPresenting: AnyObject {
    var onCancel: (() -> Void)? { get set }
    func show()
    func update(progress: Double)
    func close()
}

@MainActor
final class GIFExportProgressWindow: GIFExportProgressPresenting {
    var onCancel: (() -> Void)?
    private let panel: NSPanel
    private let statusLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 122),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("gif.progress.title")
        panel.isReleasedWhenClosed = false
        panel.level = .floating

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 122))
        statusLabel.frame = NSRect(x: 20, y: 78, width: 340, height: 22)
        contentView.addSubview(statusLabel)

        progressIndicator.frame = NSRect(x: 20, y: 48, width: 340, height: 20)
        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        contentView.addSubview(progressIndicator)

        let cancelButton = NSButton(
            title: L10n.tr("gif.progress.cancel"),
            target: self,
            action: #selector(cancelClicked)
        )
        cancelButton.frame = NSRect(x: 258, y: 10, width: 102, height: 30)
        cancelButton.bezelStyle = .rounded
        contentView.addSubview(cancelButton)
        panel.contentView = contentView
    }

    func show() {
        statusLabel.stringValue = L10n.tr("gif.progress.preparing")
        progressIndicator.doubleValue = 0
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func update(progress: Double) {
        let value = min(1, max(0, progress))
        progressIndicator.doubleValue = value
        statusLabel.stringValue = L10n.format("gif.progress.rendering", Int((value * 100).rounded()))
    }

    func close() {
        panel.orderOut(nil)
    }

    @objc
    private func cancelClicked() {
        onCancel?()
    }
}

@MainActor
final class GIFExportIntervalPanelSession {
    let token: UInt64
    private let sourceDuration: TimeInterval
    private let onComplete: (GIFExportIntervalPanelSession, GIFExportOptions?) -> Void
    private let panel: NSPanel
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let startField = NSTextField(string: "0.00")
    private let durationField = NSTextField(string: "15.00")
    private var continuation: CheckedContinuation<GIFExportOptions?, Never>?
    private var isFinished = false

    var isPresenting: Bool { !isFinished && panel.isVisible }

    init(
        token: UInt64 = 0,
        sourceDuration: TimeInterval,
        onComplete: @escaping (GIFExportIntervalPanelSession, GIFExportOptions?) -> Void
    ) {
        self.token = token
        self.sourceDuration = sourceDuration
        self.onComplete = onComplete
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 214),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("gif.interval.title")
        panel.isReleasedWhenClosed = false
        panel.level = .floating

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: 214))
        messageLabel.frame = NSRect(x: 20, y: 140, width: 390, height: 56)
        content.addSubview(messageLabel)

        let startLabel = NSTextField(labelWithString: L10n.tr("gif.interval.start"))
        startLabel.frame = NSRect(x: 20, y: 106, width: 200, height: 20)
        content.addSubview(startLabel)
        startField.frame = NSRect(x: 248, y: 102, width: 160, height: 24)
        content.addSubview(startField)

        let durationLabel = NSTextField(labelWithString: L10n.tr("gif.interval.duration"))
        durationLabel.frame = NSRect(x: 20, y: 72, width: 200, height: 20)
        content.addSubview(durationLabel)
        durationField.frame = NSRect(x: 248, y: 68, width: 160, height: 24)
        content.addSubview(durationField)

        let cancelButton = NSButton(
            title: L10n.tr("common.cancel"),
            target: self,
            action: #selector(cancelClicked)
        )
        cancelButton.frame = NSRect(x: 224, y: 18, width: 86, height: 30)
        cancelButton.keyEquivalent = "\u{1b}"
        content.addSubview(cancelButton)

        let continueButton = NSButton(
            title: L10n.tr("gif.interval.continue"),
            target: self,
            action: #selector(continueClicked)
        )
        continueButton.frame = NSRect(x: 318, y: 18, width: 90, height: 30)
        continueButton.keyEquivalent = "\r"
        content.addSubview(continueButton)
        panel.contentView = content
        panel.initialFirstResponder = startField
        messageLabel.stringValue = Self.baseMessage(sourceDuration: sourceDuration)
    }

    func show() {
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(startField)
    }

    func cancel() {
        finish(nil)
    }

    func closeWindow() {
        panel.orderOut(nil)
    }

    func attachContinuation(_ continuation: CheckedContinuation<GIFExportOptions?, Never>) {
        self.continuation = continuation
    }

    func resumeContinuation(_ options: GIFExportOptions?) {
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(returning: options)
    }

    private static func baseMessage(sourceDuration: TimeInterval) -> String {
        L10n.format(
            "gif.interval.message",
            Int(sourceDuration.rounded()),
            Int(GIFExportOptions.maximumDuration)
        )
    }

    private func finish(_ options: GIFExportOptions?) {
        guard !isFinished else { return }
        isFinished = true
        panel.orderOut(nil)
        onComplete(self, options)
    }

    @objc
    private func cancelClicked() {
        cancel()
    }

    @objc
    private func continueClicked() {
        do {
            let options = try GIFExportIntervalInput.parse(
                startText: startField.stringValue,
                durationText: durationField.stringValue,
                sourceDuration: sourceDuration
            )
            finish(options)
        } catch {
            messageLabel.stringValue = error.localizedDescription
        }
    }
}

@MainActor
enum GIFExportIntervalAlert {
    private static var activeSession: GIFExportIntervalPanelSession?
    private static var nextToken: UInt64 = 0

    static var isActive: Bool { activeSession != nil }

    static func cancelActive(ifTokenMatches token: UInt64? = nil) {
        guard token == nil || activeSession?.token == token else { return }
        activeSession?.cancel()
    }

    static func resolve(sourceDuration: TimeInterval) async -> GIFExportOptions? {
        guard activeSession == nil else { return nil }
        let token = nextToken
        nextToken &+= 1
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: nil)
                    return
                }
                let session = GIFExportIntervalPanelSession(
                    token: token,
                    sourceDuration: sourceDuration
                ) { session, options in
                    complete(options, from: session)
                }
                activeSession = session
                session.attachContinuation(continuation)
                session.show()
            }
        } onCancel: {
            Task { @MainActor in cancelActive(ifTokenMatches: token) }
        }
    }

    private static func complete(_ options: GIFExportOptions?, from session: GIFExportIntervalPanelSession) {
        guard activeSession === session else { return }
        activeSession = nil
        session.closeWindow()
        session.resumeContinuation(options)
    }
}
