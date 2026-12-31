import AppKit

// MARK: - Numeric stepper

@MainActor
final class SettingsStepperField: NSView, NSTextFieldDelegate {
    let textField = NSTextField(string: "")
    private let incrementButton: SettingsChevronButton
    private let decrementButton: SettingsChevronButton
    private let verticalDivider = NSView()
    private let horizontalDivider = NSView()

    private let minValue: Int
    private let maxValue: Int
    private let fallbackValue: Int
    private var isEditing = false
    var onValueChanged: ((Int) -> Void)?

    init(
        minValue: Int,
        maxValue: Int,
        initialValue: Int,
        fallbackValue: Int,
        accessibilityIdentifier: String? = nil
    ) {
        self.minValue = minValue
        self.maxValue = maxValue
        self.fallbackValue = fallbackValue
        incrementButton = SettingsChevronButton(direction: .up)
        decrementButton = SettingsChevronButton(direction: .down)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.5
        layer?.masksToBounds = true
        if let accessibilityIdentifier {
            textField.setAccessibilityIdentifier(accessibilityIdentifier)
        }
        buildUI()
        applyValue(initialValue)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    var value: Int {
        get { normalize(textField.stringValue) }
        set { applyValue(newValue) }
    }

    private func buildUI() {
        configureSubviews()
        addSubview(textField)
        addSubview(verticalDivider)
        addSubview(incrementButton)
        addSubview(horizontalDivider)
        addSubview(decrementButton)
        activateConstraints()
    }

    private func configureSubviews() {
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.cell = SettingsTextFieldCell.make(horizontalInset: 2)
        textField.isEditable = true
        textField.isSelectable = true
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.alignment = .center
        textField.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        textField.textColor = SettingsPalette.label
        textField.delegate = self
        textField.target = self
        textField.action = #selector(textCommitted)

        for button in [incrementButton, decrementButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
        }
        incrementButton.target = self
        incrementButton.action = #selector(incrementClicked)
        decrementButton.target = self
        decrementButton.action = #selector(decrementClicked)
        incrementButton.setAccessibilityLabel(L10n.tr("settings.capturePin.delayIncrement"))
        decrementButton.setAccessibilityLabel(L10n.tr("settings.capturePin.delayDecrement"))

        for divider in [verticalDivider, horizontalDivider] {
            divider.translatesAutoresizingMaskIntoConstraints = false
            divider.wantsLayer = true
        }
    }

    private func activateConstraints() {
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 53),
            heightAnchor.constraint(equalToConstant: 26),

            textField.leadingAnchor.constraint(equalTo: leadingAnchor),
            textField.topAnchor.constraint(equalTo: topAnchor),
            textField.bottomAnchor.constraint(equalTo: bottomAnchor),
            textField.widthAnchor.constraint(equalToConstant: 34),

            verticalDivider.leadingAnchor.constraint(equalTo: textField.trailingAnchor),
            verticalDivider.topAnchor.constraint(equalTo: topAnchor),
            verticalDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            verticalDivider.widthAnchor.constraint(equalToConstant: 0.5),

            incrementButton.leadingAnchor.constraint(equalTo: verticalDivider.trailingAnchor),
            incrementButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            incrementButton.topAnchor.constraint(equalTo: topAnchor),
            incrementButton.heightAnchor.constraint(equalToConstant: 12.75),

            horizontalDivider.leadingAnchor.constraint(equalTo: verticalDivider.trailingAnchor),
            horizontalDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            horizontalDivider.topAnchor.constraint(equalTo: incrementButton.bottomAnchor),
            horizontalDivider.heightAnchor.constraint(equalToConstant: 0.5),

            decrementButton.leadingAnchor.constraint(equalTo: verticalDivider.trailingAnchor),
            decrementButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            decrementButton.topAnchor.constraint(equalTo: horizontalDivider.bottomAnchor),
            decrementButton.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let bg = SettingsPalette.resolved(SettingsPalette.fieldBackground, appearance: effectiveAppearance)
            let border = SettingsPalette.resolved(
                isEditing ? SettingsPalette.accent : SettingsPalette.controlBorder,
                appearance: effectiveAppearance
            )
            let divider = SettingsPalette.resolved(SettingsPalette.controlBorder, appearance: effectiveAppearance)
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = border.cgColor
            layer?.borderWidth = isEditing ? 1 : 0.5
            verticalDivider.layer?.backgroundColor = divider.cgColor
            horizontalDivider.layer?.backgroundColor = divider.cgColor
        }
    }

    private func normalize(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = Int(trimmed) ?? fallbackValue
        return min(max(parsed, minValue), maxValue)
    }

    private func applyValue(_ newValue: Int) {
        let clamped = min(max(newValue, minValue), maxValue)
        textField.stringValue = "\(clamped)"
    }

    @objc
    private func textCommitted() {
        let normalized = normalize(textField.stringValue)
        applyValue(normalized)
        onValueChanged?(normalized)
    }

    @objc
    private func incrementClicked() {
        let next = min(max(value + 1, minValue), maxValue)
        applyValue(next)
        onValueChanged?(next)
    }

    @objc
    private func decrementClicked() {
        let next = max(min(value - 1, maxValue), minValue)
        applyValue(next)
        onValueChanged?(next)
    }

    func controlTextDidBeginEditing(_: Notification) {
        isEditing = true
        updateAppearance()
    }

    func controlTextDidEndEditing(_: Notification) {
        isEditing = false
        updateAppearance()
        textCommitted()
    }
}

@MainActor
final class SettingsChevronButton: NSButton {
    override var wantsUpdateLayer: Bool { false }

    enum Direction {
        case up
        case down
    }

    private let direction: Direction

    init(direction: Direction) {
        self.direction = direction
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        imagePosition = .noImage
    }

    override var acceptsFirstResponder: Bool { false }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var isHighlighted: Bool {
        didSet { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        if isHighlighted {
            let hover = SettingsPalette.resolved(SettingsPalette.hover, appearance: effectiveAppearance)
            hover.setFill()
            NSBezierPath(rect: bounds).fill()
        }
        let color = SettingsPalette.resolved(SettingsPalette.secondary, appearance: effectiveAppearance)
        let path = NSBezierPath()
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let halfWidth: CGFloat = 3.5
        let halfHeight: CGFloat = 3
        switch direction {
        case .up:
            path.move(to: NSPoint(x: center.x - halfWidth, y: center.y + halfHeight - 1))
            path.line(to: NSPoint(x: center.x, y: center.y - halfHeight + 1))
            path.line(to: NSPoint(x: center.x + halfWidth, y: center.y + halfHeight - 1))
        case .down:
            path.move(to: NSPoint(x: center.x - halfWidth, y: center.y - halfHeight + 1))
            path.line(to: NSPoint(x: center.x, y: center.y + halfHeight - 1))
            path.line(to: NSPoint(x: center.x + halfWidth, y: center.y - halfHeight + 1))
        }
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}
