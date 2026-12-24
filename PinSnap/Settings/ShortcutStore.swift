import AppKit
import Carbon.HIToolbox
import Foundation

struct HotKeyShortcut: Equatable, Sendable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let defaultCapture = HotKeyShortcut(keyCode: UInt32(kVK_F1), carbonModifiers: 0)
    static let defaultPin = HotKeyShortcut(keyCode: UInt32(kVK_F3), carbonModifiers: 0)
    static let supportedModifiersMask: UInt32 = .init(controlKey | optionKey | shiftKey | cmdKey)
    private static let primaryModifiersMask: UInt32 = .init(controlKey | optionKey | cmdKey)

    var displayString: String {
        let modifiers = modifierString(for: carbonModifiers)
        return modifiers + Self.keyName(for: keyCode)
    }

    /// 合法全局快捷键：F1–F12 可单独使用；其他按键必须搭配 ⌃ / ⌥ / ⌘ 之一（禁止仅 ⇧ + 字母拦截正常输入）。
    var isValid: Bool {
        if Self.functionKeyNames[keyCode] != nil {
            return true
        }
        return (carbonModifiers & Self.primaryModifiersMask) != 0 && Self.keyNames[keyCode] != nil
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    private static let functionKeyNames: [UInt32: String] = [
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3",
        UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
        UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
        UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12"
    ]

    private static let keyNames: [UInt32: String] = functionKeyNames.merging([
        UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
        UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
        UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
        UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
        UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
        UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
        UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
        UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
        UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
        UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
        UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
        UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
        UInt32(kVK_ANSI_9): "9",
        UInt32(kVK_ANSI_Minus): "-", UInt32(kVK_ANSI_Equal): "=",
        UInt32(kVK_ANSI_LeftBracket): "[", UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_Backslash): "\\", UInt32(kVK_ANSI_Semicolon): ";",
        UInt32(kVK_ANSI_Quote): "'", UInt32(kVK_ANSI_Comma): ",",
        UInt32(kVK_ANSI_Period): ".", UInt32(kVK_ANSI_Slash): "/",
        UInt32(kVK_ANSI_Grave): "`",
        UInt32(kVK_Space): "Space", UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫", UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓"
    ]) { current, _ in current }

    static func keyName(for keyCode: UInt32) -> String {
        keyNames[keyCode] ?? "键码 \(keyCode)"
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
        let modifiers = UInt32(rawModifiers)
        guard (modifiers & ~HotKeyShortcut.supportedModifiersMask) == 0 else {
            return fallback
        }
        let shortcut = HotKeyShortcut(keyCode: UInt32(rawKeyCode), carbonModifiers: modifiers)
        return shortcut.isValid ? shortcut : fallback
    }

    private func save(_ shortcut: HotKeyShortcut, keyCodeKey: String, modifiersKey: String) {
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        defaults.set(Int(shortcut.carbonModifiers), forKey: modifiersKey)
    }
}
