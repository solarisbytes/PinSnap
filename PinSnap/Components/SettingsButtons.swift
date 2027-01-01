import AppKit

enum SettingsButtonStyle {
    case secondary
    case small
    case plain
    case smallPlain
    case primary
    case danger
}

/// Native `NSButton` styled for Settings rows (do not override `draw(_:)` so macOS 26+ keeps Liquid Glass).
@MainActor
final class SettingsButton: NSButton {
    let style: SettingsButtonStyle

    var usesNativeBezel: Bool {
        switch style {
        case .secondary, .small, .primary, .danger: true
        case .plain, .smallPlain: false
        }
    }

    init(title: String, style: SettingsButtonStyle, target: AnyObject? = nil, action: Selector? = nil) {
        self.style = style
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        configure()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var title: String {
        didSet {
            if !usesNativeBezel { applyPlainTitle() }
        }
    }

    override var isEnabled: Bool {
        didSet {
            if !usesNativeBezel { applyPlainTitle() }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if !usesNativeBezel { applyPlainTitle() }
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        focusRingType = .default
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        guard usesNativeBezel else {
            isBordered = false
            setButtonType(.momentaryPushIn)
            applyPlainTitle()
            return
        }

        isBordered = true
        setButtonType(.momentaryPushIn)
        bezelStyle = .push
        let isSmall = style == .small
        controlSize = isSmall ? .small : .regular
        font = .systemFont(ofSize: isSmall ? 12 : 12.5)
        if #available(macOS 26.0, *) {
            prefersCompactControlSizeMetrics = true
            borderShape = .automatic
            tintProminence = style == .primary ? .primary : .automatic
        } else if style == .primary {
            bezelColor = .controlAccentColor
        }
        if style == .danger {
            hasDestructiveAction = true
        }
    }

    private func applyPlainTitle() {
        let size: CGFloat = style == .smallPlain ? 12 : 12.5
        let base = SettingsPalette.resolved(SettingsPalette.accent, appearance: effectiveAppearance)
        let color = isEnabled ? base : base.withAlphaComponent(0.45)
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: size),
                .foregroundColor: color
            ]
        )
    }
}
