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
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 132),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("gif.progress.title")
        panel.isReleasedWhenClosed = false
        panel.level = .floating

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 132))
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byWordWrapping

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false

        let cancelButton = NSButton(
            title: L10n.tr("gif.progress.cancel"),
            target: self,
            action: #selector(cancelClicked)
        )
        cancelButton.bezelStyle = .rounded

        let buttonsRow = NSStackView(views: [NSView(), cancelButton])
        buttonsRow.orientation = .horizontal
        buttonsRow.alignment = .centerY

        let stack = NSStackView(views: [statusLabel, progressIndicator, buttonsRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            progressIndicator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            progressIndicator.heightAnchor.constraint(equalToConstant: 16),
            buttonsRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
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
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("gif.interval.title")
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.contentView = makeContentView()
        panel.initialFirstResponder = startField
    }

    private func makeContentView() -> NSView {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 240))
        messageLabel.maximumNumberOfLines = 0
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.stringValue = Self.baseMessage(sourceDuration: sourceDuration)

        startField.alignment = .right
        durationField.alignment = .right
        startField.translatesAutoresizingMaskIntoConstraints = false
        durationField.translatesAutoresizingMaskIntoConstraints = false
        startField.widthAnchor.constraint(equalToConstant: 160).isActive = true
        durationField.widthAnchor.constraint(equalToConstant: 160).isActive = true

        let startRow = makeFieldRow(title: L10n.tr("gif.interval.start"), field: startField)
        let durationRow = makeFieldRow(title: L10n.tr("gif.interval.duration"), field: durationField)

        let cancelButton = NSButton(
            title: L10n.tr("common.cancel"),
            target: self,
            action: #selector(cancelClicked)
        )
        cancelButton.keyEquivalent = "\u{1b}"
        let continueButton = NSButton(
            title: L10n.tr("gif.interval.continue"),
            target: self,
            action: #selector(continueClicked)
        )
        continueButton.keyEquivalent = "\r"
        let buttonsRow = NSStackView(views: [NSView(), cancelButton, continueButton])
        buttonsRow.orientation = .horizontal
        buttonsRow.alignment = .centerY
        buttonsRow.spacing = 8

        let stack = NSStackView(views: [messageLabel, startRow, durationRow, buttonsRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            startRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            durationRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttonsRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        return content
    }

    private func makeFieldRow(title: String, field: NSTextField) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        let row = NSStackView(views: [label, NSView(), field])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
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
