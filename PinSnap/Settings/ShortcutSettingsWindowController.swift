import Carbon.HIToolbox
import Cocoa

@MainActor
final class ShortcutSettingsWindowController: NSWindowController, NSWindowDelegate {
    private var recorders: [HotKeyAction: ShortcutRecorderButton] = [:]
    private let ignoredTextView = NSTextView()
    private let copyAsFileCheckbox = NSButton(
        checkboxWithTitle: "复制截图为文件对象（写入临时 PNG 并复制 file:// URL）",
        target: nil,
        action: nil
    )
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private var onApply: (([HotKeyAction: HotKeyShortcut], [String], Bool) -> Bool)?
    var onRecordingStateChanged: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    private var isRecordingActive = false

    init(
        shortcuts: [HotKeyAction: HotKeyShortcut],
        ignoredBundleIDs: [String],
        copyAsFileEnabled: Bool,
        onApply: @escaping ([HotKeyAction: HotKeyShortcut], [String], Bool) -> Bool
    ) {
        self.onApply = onApply
        for action in HotKeyAction.allCases {
            recorders[action] = ShortcutRecorderButton(shortcut: shortcuts[action])
        }
        ignoredTextView.string = ignoredBundleIDs.joined(separator: "\n")
        copyAsFileCheckbox.state = copyAsFileEnabled ? .on : .off

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "快捷键与偏好设置"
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

    func reload(
        shortcuts: [HotKeyAction: HotKeyShortcut],
        ignoredBundleIDs: [String],
        copyAsFileEnabled: Bool
    ) {
        cancelAllRecording()
        for action in HotKeyAction.allCases {
            recorders[action]?.shortcut = shortcuts[action]
        }
        ignoredTextView.string = ignoredBundleIDs.joined(separator: "\n")
        copyAsFileCheckbox.state = copyAsFileEnabled ? .on : .off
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
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        for action in HotKeyAction.allCases {
            guard let recorder = recorders[action] else { continue }
            configureRecorder(recorder)
            stack.addArrangedSubview(makeRow(for: action, recorder: recorder))
        }

        let note = NSTextField(
            wrappingLabelWithString: "点击按钮后直接按下快捷键（支持 ⌃ / ⌥ / ⇧ / ⌘ 组合键或 F1–F12 单键），按 Esc 取消录制。"
        )
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        stack.addArrangedSubview(note)

        buildIgnoreAndCopySection(in: stack)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .systemOrange
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(buildButtonsRow())

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18)
        ])
    }

    private func buildIgnoreAndCopySection(in stack: NSStackView) {
        let ignoreTitle = NSTextField(labelWithString: "忽略热键的应用 Bundle ID（每行一个）：")
        ignoreTitle.font = .systemFont(ofSize: 12, weight: .medium)
        stack.addArrangedSubview(ignoreTitle)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        ignoredTextView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        ignoredTextView.isRichText = false
        ignoredTextView.isAutomaticDashSubstitutionEnabled = false
        ignoredTextView.isAutomaticQuoteSubstitutionEnabled = false
        ignoredTextView.isAutomaticSpellingCorrectionEnabled = false
        ignoredTextView.isAutomaticTextReplacementEnabled = false
        scrollView.documentView = ignoredTextView
        stack.addArrangedSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.widthAnchor.constraint(equalToConstant: 430),
            scrollView.heightAnchor.constraint(equalToConstant: 78)
        ])

        stack.addArrangedSubview(copyAsFileCheckbox)
        let cacheNote = NSTextField(
            wrappingLabelWithString: "开启“复制为文件对象”时会在沙盒临时目录保留最近 5 张 PNG，关闭或退出应用时自动清理。"
        )
        cacheNote.font = .systemFont(ofSize: 11)
        cacheNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(cacheNote)
    }

    private func buildButtonsRow() -> NSStackView {
        let saveButton = NSButton(title: "保存", target: self, action: #selector(saveClicked(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let resetButton = NSButton(title: "恢复默认", target: self, action: #selector(resetClicked(_:)))
        resetButton.bezelStyle = .rounded

        let buttons = NSStackView(views: [saveButton, resetButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        return buttons
    }

    private func makeRow(for action: HotKeyAction, recorder: ShortcutRecorderButton) -> NSStackView {
        let label = NSTextField(labelWithString: "\(action.title)：")
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 150).isActive = true

        var views: [NSView] = [label, recorder]
        if action.defaultShortcut == nil {
            let clearButton = NSButton(title: "清除", target: self, action: #selector(clearClicked(_:)))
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
            self?.statusLabel.stringValue = message
        }
        recorder.onBeginRecording = { [weak self] active in
            guard let self else { return }
            for (_, other) in recorders where other !== active {
                other.cancelRecording()
            }
            statusLabel.stringValue = ""
            syncRecordingState()
        }
        recorder.onEndRecording = { [weak self] in
            self?.syncRecordingState()
        }
    }

    private func cancelAllRecording() {
        for (_, recorder) in recorders {
            recorder.cancelRecording()
        }
        syncRecordingState()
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
        statusLabel.stringValue = ""
    }

    @objc
    private func resetClicked(_: NSButton) {
        var defaults: [HotKeyAction: HotKeyShortcut] = [:]
        for action in HotKeyAction.allCases {
            if let def = action.defaultShortcut {
                defaults[action] = def
            }
        }
        reload(shortcuts: defaults, ignoredBundleIDs: [], copyAsFileEnabled: false)
    }

    @objc
    private func saveClicked(_: NSButton) {
        guard let onApply else { return }
        cancelAllRecording()
        var shortcuts: [HotKeyAction: HotKeyShortcut] = [:]
        for action in HotKeyAction.allCases {
            if let shortcut = recorders[action]?.shortcut {
                shortcuts[action] = shortcut
            }
        }
        if let conflict = ShortcutStore.findConflict(in: shortcuts) {
            let alert = NSAlert()
            alert.messageText = "快捷键重复"
            alert.informativeText = "“\(conflict.0.title)”与“\(conflict.1.title)”的快捷键不能相同，请选择不同的按键。"
            alert.runModal()
            return
        }
        let rawLines = ignoredTextView.string.components(separatedBy: .newlines)
        let ignored = ShortcutStore.normalizeBundleIdentifiers(rawLines)
        let copyAsFile = copyAsFileCheckbox.state == .on
        if onApply(shortcuts, ignored, copyAsFile) {
            close()
        }
    }
}

@MainActor
private final class ShortcutRecorderButton: NSButton {
    var shortcut: HotKeyShortcut? {
        didSet {
            if !isRecording {
                title = shortcut?.displayString ?? "未设置"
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
        title = shortcut?.displayString ?? "未设置"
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
        title = shortcut?.displayString ?? "未设置"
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
