import Carbon.HIToolbox
import Cocoa

@MainActor
final class ShortcutRecorderButton: NSButton {
    var shortcut: HotKeyShortcut? {
        didSet {
            if !isRecording {
                title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
            }
        }
    }

    var actionTitle: String = ""
    var allowsClear = false
    var onValidationMessage: ((String) -> Void)?
    var onBeginRecording: ((ShortcutRecorderButton) -> Void)?
    var onEndRecording: (() -> Void)?
    var onShortcutChanged: (() -> Void)?
    var validateCandidate: ((HotKeyShortcut) -> String?)?

    private(set) var isRecording = false

    override var acceptsFirstResponder: Bool { true }

    init(shortcut: HotKeyShortcut?) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        bezelStyle = .rounded
        controlSize = .small
        font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
        target = self
        action = #selector(beginRecording)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    @objc
    func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        state = .on
        bezelColor = .controlAccentColor
        title = L10n.tr("settings.shortcuts.recording")
        onBeginRecording?(self)
        window?.makeFirstResponder(self)
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        state = .off
        bezelColor = nil
        title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
        onEndRecording?()
    }

    func clearShortcut() {
        cancelRecording()
        shortcut = nil
        onValidationMessage?("")
        onShortcutChanged?()
    }

    override func resignFirstResponder() -> Bool {
        onValidationMessage?("")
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
        if Int(event.keyCode) == kVK_Delete || Int(event.keyCode) == kVK_ForwardDelete {
            if allowsClear {
                clearShortcut()
            } else {
                onValidationMessage?(L10n.tr("settings.shortcuts.required"))
                cancelRecording()
            }
            return true
        }
        let modifiers = HotKeyShortcut.carbonModifiers(from: event.modifierFlags)
        let candidate = HotKeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: modifiers)
        guard candidate.isValid else {
            onValidationMessage?(L10n.tr("settings.shortcuts.modifierNote"))
            return true
        }
        if let conflict = validateCandidate?(candidate) {
            onValidationMessage?(conflict)
            cancelRecording()
            return true
        }
        shortcut = candidate
        onValidationMessage?("")
        cancelRecording()
        onShortcutChanged?()
        return true
    }
}
