import AppKit

// MARK: - Numeric stepper

/// Native `NSTextField` + `NSStepper` composite for bounded integer preferences.
@MainActor
final class SettingsStepperField: NSView, NSTextFieldDelegate {
    let textField = NSTextField(string: "")
    let stepper = NSStepper()

    private let minValue: Int
    private let maxValue: Int
    private let fallbackValue: Int
    private var lastCommittedValue: Int
    private var isStepping = false
    var onValueChanged: ((Int) -> Void)?

    init(
        minValue: Int,
        maxValue: Int,
        initialValue: Int,
        fallbackValue: Int,
        accessibilityIdentifier: String? = nil,
        accessibilityLabel: String? = nil
    ) {
        self.minValue = minValue
        self.maxValue = maxValue
        self.fallbackValue = fallbackValue
        lastCommittedValue = min(max(initialValue, minValue), maxValue)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        if let accessibilityIdentifier {
            textField.setAccessibilityIdentifier(accessibilityIdentifier)
        }
        buildUI(accessibilityLabel: accessibilityLabel)
        applyValue(initialValue)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    var value: Int {
        get { normalize(textField.stringValue) }
        set { applyValue(newValue) }
    }

    private func buildUI(accessibilityLabel: String?) {
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.isEditable = true
        textField.isSelectable = true
        textField.isBordered = true
        textField.isBezeled = true
        textField.bezelStyle = .roundedBezel
        textField.usesSingleLineMode = true
        textField.cell?.isScrollable = true
        textField.focusRingType = .default
        textField.alignment = .center
        textField.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        textField.textColor = SettingsPalette.label
        textField.delegate = self
        textField.target = self
        textField.action = #selector(textCommitted)

        stepper.translatesAutoresizingMaskIntoConstraints = false
        stepper.controlSize = .small
        stepper.minValue = Double(minValue)
        stepper.maxValue = Double(maxValue)
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepperChanged)
        if let accessibilityLabel {
            textField.setAccessibilityLabel(accessibilityLabel)
            stepper.setAccessibilityLabel(accessibilityLabel)
        }

        addSubview(textField)
        addSubview(stepper)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            textField.leadingAnchor.constraint(equalTo: leadingAnchor),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),
            textField.widthAnchor.constraint(equalToConstant: 42),
            textField.heightAnchor.constraint(equalToConstant: 24),

            stepper.leadingAnchor.constraint(equalTo: textField.trailingAnchor, constant: 4),
            stepper.trailingAnchor.constraint(equalTo: trailingAnchor),
            stepper.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    private func clamped(_ rawValue: Int) -> Int {
        min(max(rawValue, minValue), maxValue)
    }

    private func normalize(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return clamped(Int(trimmed) ?? fallbackValue)
    }

    private func applyValue(_ newValue: Int) {
        let bounded = clamped(newValue)
        lastCommittedValue = bounded
        textField.stringValue = "\(bounded)"
        stepper.integerValue = bounded
    }

    private func commitIfChanged(_ newValue: Int) {
        let previous = lastCommittedValue
        applyValue(newValue)
        if lastCommittedValue != previous {
            onValueChanged?(lastCommittedValue)
        }
    }

    @objc
    private func textCommitted() {
        commitIfChanged(normalize(textField.stringValue))
    }

    @objc
    private func stepperChanged() {
        let next = clamped(stepper.integerValue)
        if textField.currentEditor() != nil {
            isStepping = true
            window?.makeFirstResponder(nil)
            isStepping = false
        }
        commitIfChanged(next)
    }

    func controlTextDidChange(_: Notification) {
        let trimmed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            stepper.integerValue = clamped(parsed)
        }
    }

    func controlTextDidEndEditing(_: Notification) {
        guard !isStepping else { return }
        textCommitted()
    }
}
