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
    private static let spaceKeyCode = UInt32(kVK_Space)

    var displayString: String {
        let modifiers = modifierString(for: carbonModifiers)
        return modifiers + Self.keyName(for: keyCode)
    }

    /// Valid global shortcuts: F1-F12 may be used alone; other keys require one of ⌃ / ⌥ / ⌘ (⇧ + letter alone is
    /// forbidden because it intercepts normal input).
    var isValid: Bool {
        if Self.functionKeyNames[keyCode] != nil {
            return true
        }
        guard (carbonModifiers & Self.primaryModifiersMask) != 0 else { return false }
        return keyCode == Self.spaceKeyCode || Self.keyNames[keyCode] != nil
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
        UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫", UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓"
    ]) { current, _ in current }

    static func keyName(for keyCode: UInt32) -> String {
        if keyCode == spaceKeyCode { return L10n.tr("shortcut.key.space") }
        return keyNames[keyCode] ?? L10n.format("shortcut.keyCode", Int(keyCode))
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

enum HotKeyAction: String, CaseIterable, Identifiable, Sendable {
    case capture
    case pin
    case captureLastRegionCopy
    case captureLastRegionPin
    case captureOCR
    case togglePinsVisibility
    case restoreAllMouseEvents
    case reopenLastClosedPin
    case delayedCapture
    case openWhiteboard
    case openCodeCard
    case recordScreen

    var id: String { rawValue }

    var carbonID: UInt32 {
        switch self {
        case .capture: 1
        case .pin: 2
        case .captureLastRegionCopy: 3
        case .captureLastRegionPin: 4
        case .captureOCR: 5
        case .togglePinsVisibility: 6
        case .restoreAllMouseEvents: 7
        case .reopenLastClosedPin: 8
        case .delayedCapture: 9
        case .openWhiteboard: 10
        case .openCodeCard: 11
        case .recordScreen: 12
        }
    }

    var title: String {
        switch self {
        case .capture: L10n.tr("hotkey.capture")
        case .pin: L10n.tr("hotkey.pin")
        case .captureLastRegionCopy: L10n.tr("hotkey.captureLastRegionCopy")
        case .captureLastRegionPin: L10n.tr("hotkey.captureLastRegionPin")
        case .captureOCR: L10n.tr("hotkey.captureOCR")
        case .togglePinsVisibility: L10n.tr("hotkey.togglePinsVisibility")
        case .restoreAllMouseEvents: L10n.tr("hotkey.restoreAllMouseEvents")
        case .reopenLastClosedPin: L10n.tr("hotkey.reopenLastClosedPin")
        case .delayedCapture: L10n.tr("hotkey.delayedCapture")
        case .openWhiteboard: L10n.tr("hotkey.openWhiteboard")
        case .openCodeCard: L10n.tr("hotkey.openCodeCard")
        case .recordScreen: L10n.tr("record.shortcut.title")
        }
    }

    var defaultShortcut: HotKeyShortcut? {
        switch self {
        case .capture: .defaultCapture
        case .pin: .defaultPin
        case .captureLastRegionCopy, .captureLastRegionPin, .captureOCR,
             .togglePinsVisibility, .restoreAllMouseEvents, .reopenLastClosedPin,
             .delayedCapture, .openWhiteboard, .openCodeCard, .recordScreen:
            nil
        }
    }

    static func from(carbonID: UInt32) -> HotKeyAction? {
        allCases.first { $0.carbonID == carbonID }
    }
}

final class ShortcutStore {
    private enum Key {
        static let captureKeyCode = "shortcut.capture.keyCode"
        static let captureModifiers = "shortcut.capture.modifiers"
        static let pinKeyCode = "shortcut.pin.keyCode"
        static let pinModifiers = "shortcut.pin.modifiers"
        static let ignoredBundleIDs = "hotkeys.ignoredBundleIDs"

        static func keyCode(for action: HotKeyAction) -> String {
            switch action {
            case .capture: captureKeyCode
            case .pin: pinKeyCode
            default: "shortcut.\(action.rawValue).keyCode"
            }
        }

        static func modifiers(for action: HotKeyAction) -> String {
            switch action {
            case .capture: captureModifiers
            case .pin: pinModifiers
            default: "shortcut.\(action.rawValue).modifiers"
            }
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var captureShortcut: HotKeyShortcut {
        get { shortcut(for: .capture) ?? .defaultCapture }
        set { setShortcut(newValue, for: .capture) }
    }

    var pinShortcut: HotKeyShortcut {
        get { shortcut(for: .pin) ?? .defaultPin }
        set { setShortcut(newValue, for: .pin) }
    }

    var allShortcuts: [HotKeyAction: HotKeyShortcut] {
        var result: [HotKeyAction: HotKeyShortcut] = [:]
        for action in HotKeyAction.allCases {
            if let shortcut = shortcut(for: action) {
                result[action] = shortcut
            }
        }
        return result
    }

    var ignoredBundleIdentifiers: [String] {
        get {
            Self.normalizeBundleIdentifiers(defaults.stringArray(forKey: Key.ignoredBundleIDs) ?? [])
        }
        set {
            defaults.set(Self.normalizeBundleIdentifiers(newValue), forKey: Key.ignoredBundleIDs)
        }
    }

    func shouldIgnoreHotKey(forBundleID bundleID: String?) -> Bool {
        guard let normalized = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty
        else { return false }
        return ignoredBundleIdentifiers.contains(normalized)
    }

    static func normalizeBundleIdentifiers(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in raw {
            let normalized = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    func shortcut(for action: HotKeyAction) -> HotKeyShortcut? {
        let keyCodeKey = Key.keyCode(for: action)
        let modifiersKey = Key.modifiers(for: action)
        guard defaults.object(forKey: keyCodeKey) != nil else {
            return action.defaultShortcut
        }
        let rawKeyCode = defaults.integer(forKey: keyCodeKey)
        if rawKeyCode < 0 {
            return action.defaultShortcut
        }
        let rawModifiers = defaults.integer(forKey: modifiersKey)
        guard rawKeyCode <= Int(UInt32.max), rawModifiers >= 0, rawModifiers <= Int(UInt32.max) else {
            return action.defaultShortcut
        }
        let modifiers = UInt32(rawModifiers)
        guard (modifiers & ~HotKeyShortcut.supportedModifiersMask) == 0 else {
            return action.defaultShortcut
        }
        let shortcut = HotKeyShortcut(keyCode: UInt32(rawKeyCode), carbonModifiers: modifiers)
        return shortcut.isValid ? shortcut : action.defaultShortcut
    }

    func setShortcut(_ shortcut: HotKeyShortcut?, for action: HotKeyAction) {
        let keyCodeKey = Key.keyCode(for: action)
        let modifiersKey = Key.modifiers(for: action)
        if let shortcut {
            defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
            defaults.set(Int(shortcut.carbonModifiers), forKey: modifiersKey)
        } else {
            // Use -1 to explicitly mark that the user cleared this optional shortcut.
            defaults.set(-1, forKey: keyCodeKey)
            defaults.removeObject(forKey: modifiersKey)
        }
    }

    static func areDistinct(_ lhs: HotKeyShortcut, _ rhs: HotKeyShortcut) -> Bool {
        lhs.keyCode != rhs.keyCode || lhs.carbonModifiers != rhs.carbonModifiers
    }

    /// Checks the given shortcut dictionary for duplicate bindings and returns the two conflicting action names.
    static func findConflict(in shortcuts: [HotKeyAction: HotKeyShortcut]) -> (HotKeyAction, HotKeyAction)? {
        let ordered = HotKeyAction.allCases.compactMap { action in
            shortcuts[action].map { (action, $0) }
        }
        for firstIndex in ordered.indices {
            for secondIndex in ordered.indices where secondIndex > firstIndex {
                if !areDistinct(ordered[firstIndex].1, ordered[secondIndex].1) {
                    return (ordered[firstIndex].0, ordered[secondIndex].0)
                }
            }
        }
        return nil
    }
}
