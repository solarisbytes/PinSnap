import Carbon.HIToolbox
import Cocoa

@MainActor
final class SettingsShortcutsTabView: NSView {
    private var recorders: [HotKeyAction: ShortcutRecorderButton] = [:]
    private var isRecordingActive = false
    var onRecordingStateChanged: ((Bool) -> Void)?
    var onStatusMessage: ((String) -> Void)?

    init(shortcuts: [HotKeyAction: HotKeyShortcut]) {
        super.init(frame: .zero)
        for action in HotKeyAction.allCases {
            recorders[action] = ShortcutRecorderButton(shortcut: shortcuts[action])
        }
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func reload(shortcuts: [HotKeyAction: HotKeyShortcut]) {
        cancelAllRecording()
        for action in HotKeyAction.allCases {
            recorders[action]?.shortcut = shortcuts[action]
        }
    }

    func currentShortcuts() -> [HotKeyAction: HotKeyShortcut] {
        var result: [HotKeyAction: HotKeyShortcut] = [:]
        for action in HotKeyAction.allCases {
            if let shortcut = recorders[action]?.shortcut {
                result[action] = shortcut
            }
        }
        return result
    }

    func cancelAllRecording() {
        for (_, recorder) in recorders {
            recorder.cancelRecording()
        }
        syncRecordingState()
    }

    private func buildUI() {
        let note = NSTextField(
            wrappingLabelWithString: L10n.tr("settings.shortcuts.recordNote")
        )
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false

        let documentView = NSView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 10
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        for action in HotKeyAction.allCases {
            guard let recorder = recorders[action] else { continue }
            configureRecorder(recorder)
            rowsStack.addArrangedSubview(makeRow(for: action, recorder: recorder))
        }

        documentView.addSubview(rowsStack)
        NSLayoutConstraint.activate([
            rowsStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 8),
            rowsStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -8),
            rowsStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 8),
            rowsStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -8)
        ])

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        addSubview(scrollView)
        addSubview(note)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            scrollView.bottomAnchor.constraint(equalTo: note.topAnchor, constant: -10),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            note.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            note.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
    }

    private func makeRow(for action: HotKeyAction, recorder: ShortcutRecorderButton) -> NSStackView {
        let label = NSTextField(labelWithString: L10n.format("settings.shortcuts.rowLabel", action.title))
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 175).isActive = true

        var views: [NSView] = [label, recorder]
        if action.defaultShortcut == nil {
            let clearButton = NSButton(
                title: L10n.tr("settings.shortcuts.clear"),
                target: self,
                action: #selector(clearClicked(_:))
            )
            clearButton.bezelStyle = .rounded
            clearButton.controlSize = .small
            clearButton.tag = Int(action.carbonID)
            views.append(clearButton)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 10
        return row
    }

    private func configureRecorder(_ recorder: ShortcutRecorderButton) {
        recorder.onValidationMessage = { [weak self] message in
            self?.onStatusMessage?(message)
        }
        recorder.onBeginRecording = { [weak self] active in
            guard let self else { return }
            for (_, other) in recorders where other !== active {
                other.cancelRecording()
            }
            onStatusMessage?("")
            syncRecordingState()
        }
        recorder.onEndRecording = { [weak self] in
            self?.syncRecordingState()
        }
    }

    private func syncRecordingState() {
        let nowActive = recorders.values.contains { $0.isRecording }
        guard nowActive != isRecordingActive else { return }
        isRecordingActive = nowActive
        onRecordingStateChanged?(nowActive)
    }

    @objc
    private func clearClicked(_ sender: NSButton) {
        guard let action = HotKeyAction.from(carbonID: UInt32(max(0, sender.tag))) else { return }
        recorders[action]?.cancelRecording()
        recorders[action]?.shortcut = nil
        onStatusMessage?("")
    }
}

@MainActor
final class ShortcutRecorderButton: NSButton {
    var shortcut: HotKeyShortcut? {
        didSet {
            if !isRecording {
                title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
            }
        }
    }

    var onValidationMessage: ((String) -> Void)?
    var onBeginRecording: ((ShortcutRecorderButton) -> Void)?
    var onEndRecording: (() -> Void)?

    private(set) var isRecording = false

    override var acceptsFirstResponder: Bool { true }

    init(shortcut: HotKeyShortcut?) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        bezelStyle = .rounded
        title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
        target = self
        action = #selector(beginRecording)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    @objc
    func beginRecording() {
        isRecording = true
        state = .on
        title = L10n.tr("settings.shortcuts.recording")
        onBeginRecording?(self)
        window?.makeFirstResponder(self)
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        state = .off
        title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
        onEndRecording?()
    }

    override func resignFirstResponder() -> Bool {
        cancelRecording()
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        return handleRecordedKey(event)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        _ = handleRecordedKey(event)
    }

    private func handleRecordedKey(_ event: NSEvent) -> Bool {
        if Int(event.keyCode) == kVK_Escape {
            onValidationMessage?("")
            cancelRecording()
            return true
        }
        let modifiers = HotKeyShortcut.carbonModifiers(from: event.modifierFlags)
        let candidate = HotKeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: modifiers)
        guard candidate.isValid else {
            onValidationMessage?(L10n.tr("settings.shortcuts.modifierNote"))
            return true
        }
        shortcut = candidate
        onValidationMessage?("")
        cancelRecording()
        return true
    }
}
