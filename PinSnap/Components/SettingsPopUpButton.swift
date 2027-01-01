import AppKit

/// Native `NSPopUpButton` sized for Settings rows (do not override `draw(_:)` so macOS 26+ keeps Liquid Glass).
@MainActor
final class SettingsPopUpButton: NSPopUpButton {
    override init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
        super.init(frame: buttonFrame, pullsDown: flag)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = true
        focusRingType = .default
        controlSize = .regular
        font = .systemFont(ofSize: 12.5)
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

    override var intrinsicContentSize: NSSize {
        let native = super.intrinsicContentSize
        return NSSize(width: max(96, native.width), height: native.height)
    }
}
