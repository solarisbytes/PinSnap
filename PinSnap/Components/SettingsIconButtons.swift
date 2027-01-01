import AppKit

/// Native borderless SF Symbol icon button for Settings rows.
@MainActor
final class SettingsIconButton: NSButton {
    init(
        symbolName: String,
        pointSize: CGFloat,
        weight: NSFont.Weight = .medium,
        size: CGFloat,
        tint: NSColor = SettingsPalette.tertiary,
        accessibilityLabel: String,
        target: AnyObject?,
        action: Selector?
    ) {
        super.init(frame: .zero)
        title = ""
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .default
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabel)
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        contentTintColor = tint
        setAccessibilityLabel(accessibilityLabel)
        toolTip = accessibilityLabel
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }
}

/// Native borderless add-row button with leading SF Symbol plus icon.
@MainActor
final class SettingsAddAppButton: NSButton {
    private var baseTitle: String
    private var isSyncingAttributedTitle = false

    init(title: String, target: AnyObject?, action: Selector?) {
        baseTitle = title
        super.init(frame: .zero)
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .default
        alignment = .left
        imagePosition = .imageLeading
        image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        setAccessibilityLabel(title)
        heightAnchor.constraint(equalToConstant: 40).isActive = true
        applyStyle()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var title: String {
        didSet {
            guard !isSyncingAttributedTitle else { return }
            baseTitle = title
            setAccessibilityLabel(title)
            applyStyle()
        }
    }

    override var isEnabled: Bool {
        didSet { applyStyle() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyStyle()
    }

    private func applyStyle() {
        let color = isEnabled ? SettingsPalette.accent : SettingsPalette.tertiary
        contentTintColor = color
        isSyncingAttributedTitle = true
        defer { isSyncingAttributedTitle = false }
        attributedTitle = NSAttributedString(
            string: " " + baseTitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: color
            ]
        )
    }
}
