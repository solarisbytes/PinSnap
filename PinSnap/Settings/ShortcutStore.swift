import Carbon.HIToolbox
import Foundation

struct HotKeyShortcut: Equatable, Sendable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let defaultCapture = HotKeyShortcut(keyCode: UInt32(kVK_F1), carbonModifiers: 0)
    static let defaultPin = HotKeyShortcut(keyCode: UInt32(kVK_F3), carbonModifiers: 0)

    var displayString: String {
        let modifiers = modifierString(for: carbonModifiers)
        return modifiers + Self.keyName(for: keyCode)
    }

    private static let functionKeyNames: [UInt32: String] = [
        UInt32(kVK_F1): "F1",
        UInt32(kVK_F2): "F2",
        UInt32(kVK_F3): "F3",
        UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5",
        UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7",
        UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9",
        UInt32(kVK_F10): "F10",
        UInt32(kVK_F11): "F11",
        UInt32(kVK_F12): "F12"
    ]

    static func keyName(for keyCode: UInt32) -> String {
        functionKeyNames[keyCode] ?? "键码 \(keyCode)"
    }

    private func modifierString(for modifiers: UInt32) -> String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result
    }
}

final class ShortcutStore {
    private enum Key {
        static let captureKeyCode = "shortcut.capture.keyCode"
        static let captureModifiers = "shortcut.capture.modifiers"
        static let pinKeyCode = "shortcut.pin.keyCode"
        static let pinModifiers = "shortcut.pin.modifiers"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var captureShortcut: HotKeyShortcut {
        get {
            load(keyCodeKey: Key.captureKeyCode, modifiersKey: Key.captureModifiers, fallback: .defaultCapture)
        }
        set {
            save(newValue, keyCodeKey: Key.captureKeyCode, modifiersKey: Key.captureModifiers)
        }
    }

    var pinShortcut: HotKeyShortcut {
        get {
            load(keyCodeKey: Key.pinKeyCode, modifiersKey: Key.pinModifiers, fallback: .defaultPin)
        }
        set {
            save(newValue, keyCodeKey: Key.pinKeyCode, modifiersKey: Key.pinModifiers)
        }
    }

    static func areDistinct(_ lhs: HotKeyShortcut, _ rhs: HotKeyShortcut) -> Bool {
        lhs.keyCode != rhs.keyCode || lhs.carbonModifiers != rhs.carbonModifiers
    }

    private func load(keyCodeKey: String, modifiersKey: String, fallback: HotKeyShortcut) -> HotKeyShortcut {
        guard defaults.object(forKey: keyCodeKey) != nil else { return fallback }
        let rawKeyCode = defaults.integer(forKey: keyCodeKey)
        let rawModifiers = defaults.integer(forKey: modifiersKey)
        guard rawKeyCode >= 0, rawKeyCode <= Int(UInt32.max),
              rawModifiers >= 0, rawModifiers <= Int(UInt32.max)
        else {
            return fallback
        }
        return HotKeyShortcut(keyCode: UInt32(rawKeyCode), carbonModifiers: UInt32(rawModifiers))
    }

    private func save(_ shortcut: HotKeyShortcut, keyCodeKey: String, modifiersKey: String) {
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        defaults.set(Int(shortcut.carbonModifiers), forKey: modifiersKey)
    }
}
