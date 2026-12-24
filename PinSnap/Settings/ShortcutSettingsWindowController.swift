import Carbon.HIToolbox
import Cocoa

@MainActor
final class ShortcutSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let captureRecorder: ShortcutRecorderButton
    private let pinRecorder: ShortcutRecorderButton
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private var onApply: ((HotKeyShortcut, HotKeyShortcut) -> Bool)?
    var onRecordingStateChanged: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    private var isRecordingActive = false

    init(
        capture: HotKeyShortcut,
        pin: HotKeyShortcut,
        onApply: @escaping (HotKeyShortcut, HotKeyShortcut) -> Bool
    ) {
        self.onApply = onApply
        captureRecorder = ShortcutRecorderButton(shortcut: capture)
        pinRecorder = ShortcutRecorderButton(shortcut: pin)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "快捷键设置"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        buildContent()
        window.center()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func showWindowAndActivate() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func reload(capture: HotKeyShortcut, pin: HotKeyShortcut) {
        cancelAllRecording()
        captureRecorder.shortcut = capture
        pinRecorder.shortcut = pin
        statusLabel.stringValue = ""
    }

    func windowWillClose(_: Notification) {
        cancelAllRecording()
        onClose?()
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        configureRecorder(captureRecorder)
        configureRecorder(pinRecorder)

        stack.addArrangedSubview(makeRow(title: "截图快捷键：", recorder: captureRecorder))
        stack.addArrangedSubview(makeRow(title: "贴图快捷键：", recorder: pinRecorder))

        let note = NSTextField(
            wrappingLabelWithString: "点击输入框后直接按下快捷键（支持 ⌃ / ⌥ / ⇧ / ⌘ 组合键或 F1–F12 单键），按 Esc 取消录制。"
        )
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        stack.addArrangedSubview(note)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .systemOrange
        stack.addArrangedSubview(statusLabel)

        let saveButton = NSButton(title: "保存", target: self, action: #selector(saveClicked(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let resetButton = NSButton(title: "恢复默认", target: self, action: #selector(resetClicked(_:)))
        resetButton.bezelStyle = .rounded

        let buttons = NSStackView(views: [saveButton, resetButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        stack.addArrangedSubview(buttons)

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20)
        ])
    }

    private func configureRecorder(_ recorder: ShortcutRecorderButton) {
        recorder.onValidationMessage = { [weak self] message in
            self?.statusLabel.stringValue = message
        }
        recorder.onBeginRecording = { [weak self] active in
            guard let self else { return }
            let other = active === captureRecorder ? pinRecorder : captureRecorder
            other.cancelRecording()
            statusLabel.stringValue = ""
            syncRecordingState()
        }
        recorder.onEndRecording = { [weak self] in
            self?.syncRecordingState()
        }
    }

    private func cancelAllRecording() {
        captureRecorder.cancelRecording()
        pinRecorder.cancelRecording()
        syncRecordingState()
    }

    private func syncRecordingState() {
        let nowActive = captureRecorder.isRecording || pinRecorder.isRecording
        guard nowActive != isRecordingActive else { return }
        isRecordingActive = nowActive
        onRecordingStateChanged?(nowActive)
    }

    private func makeRow(title: String, recorder: ShortcutRecorderButton) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        let row = NSStackView(views: [label, recorder])
        row.orientation = .horizontal
        row.spacing = 12
        return row
    }

    @objc
    private func resetClicked(_: NSButton) {
        reload(capture: .defaultCapture, pin: .defaultPin)
    }

    @objc
    private func saveClicked(_: NSButton) {
        guard let onApply else { return }
        cancelAllRecording()
        let capture = captureRecorder.shortcut
        let pin = pinRecorder.shortcut
        guard ShortcutStore.areDistinct(capture, pin) else {
            let alert = NSAlert()
            alert.messageText = "快捷键重复"
            alert.informativeText = "截图与贴图快捷键不能相同，请选择不同的按键。"
            alert.runModal()
            return
        }
        if onApply(capture, pin) {
            close()
        }
    }
}

@MainActor
private final class ShortcutRecorderButton: NSButton {
    var shortcut: HotKeyShortcut {
        didSet {
            if !isRecording {
                title = shortcut.displayString
            }
        }
    }

    var onValidationMessage: ((String) -> Void)?
    var onBeginRecording: ((ShortcutRecorderButton) -> Void)?
    var onEndRecording: (() -> Void)?

    private(set) var isRecording = false

    override var acceptsFirstResponder: Bool { true }

    init(shortcut: HotKeyShortcut) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        bezelStyle = .rounded
        title = shortcut.displayString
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
        title = "请按下快捷键…"
        onBeginRecording?(self)
        window?.makeFirstResponder(self)
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        state = .off
        title = shortcut.displayString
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
            onValidationMessage?("非功能键需搭配 ⌃ / ⌥ / ⌘ 组合使用")
            return true
        }
        shortcut = candidate
        onValidationMessage?("")
        cancelRecording()
        return true
    }
}
