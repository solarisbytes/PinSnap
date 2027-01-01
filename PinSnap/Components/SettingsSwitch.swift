import AppKit

/// Native `NSSwitch` with keyboard Space toggling and focus-ring tracking for Settings rows.
@MainActor
final class SettingsSwitch: NSSwitch {
    private static let spaceKeyCode: UInt16 = 49
    private static let disallowedSpaceModifiers: NSEvent.ModifierFlags = [.command, .control, .option]

    var isFocusRingVisible: Bool {
        isEnabled && window?.firstResponder === self
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        controlSize = .small
        focusRingType = .default
        if #available(macOS 26.0, *) {
            prefersCompactControlSizeMetrics = true
        }
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func performClick(_ sender: Any?) {
        guard isEnabled else { return }
        if window?.isVisible == true {
            super.performClick(sender)
        } else {
            toggle()
        }
    }

    override func keyDown(with event: NSEvent) {
        let isPlainSpace = event.keyCode == Self.spaceKeyCode
            && !event.isARepeat
            && event.modifierFlags.isDisjoint(with: Self.disallowedSpaceModifiers)
        if isPlainSpace {
            toggle()
        } else {
            super.keyDown(with: event)
        }
    }

    private func toggle() {
        guard isEnabled else { return }
        let next: NSControl.StateValue = state == .on ? .off : .on
        if window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animator().state = next
        } else {
            state = next
        }
        if let action {
            _ = sendAction(action, to: target)
        }
    }
}
