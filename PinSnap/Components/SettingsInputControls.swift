import AppKit

// MARK: - Text field

@MainActor
final class SettingsTextField: NSTextField {
    var isInvalid = false {
        didSet { updateInvalidStyling() }
    }

    private let fieldHeight: CGFloat

    init(string: String = "", height: CGFloat = 26) {
        fieldHeight = height
        super.init(frame: .zero)
        configure()
        stringValue = string
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        isEditable = true
        isSelectable = true
        isBordered = true
        isBezeled = true
        bezelStyle = .roundedBezel
        drawsBackground = true
        usesSingleLineMode = true
        cell?.isScrollable = true
        focusRingType = .default
        font = .systemFont(ofSize: 13)
        textColor = SettingsPalette.label
        wantsLayer = true
        layer?.cornerRadius = 6
        heightAnchor.constraint(equalToConstant: fieldHeight).isActive = true
        updateInvalidStyling()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateInvalidStyling()
    }

    private func updateInvalidStyling() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isInvalid {
                layer.borderColor = SettingsPalette.red.cgColor
                layer.borderWidth = 1
            } else {
                layer.borderColor = nil
                layer.borderWidth = 0
            }
        }
    }
}

// MARK: - Slider

/// Native `NSSlider` configured for Settings rows (do not override `draw(_:)` so macOS 26+ keeps Liquid Glass).
@MainActor
final class SettingsSlider: NSSlider {
    convenience init(
        value: Double,
        minValue: Double,
        maxValue: Double,
        target: AnyObject?,
        action: Selector?
    ) {
        self.init(frame: .zero)
        self.minValue = minValue
        self.maxValue = maxValue
        doubleValue = value
        self.target = target
        self.action = action
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        controlSize = .small
        focusRingType = .default
        if #available(macOS 26.0, *) {
            prefersCompactControlSizeMetrics = true
            tintProminence = .primary
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }
}
