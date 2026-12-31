import AppKit

/// Composite numeric input row: label + text field + stepper + preset buttons kept in sync with normalization.
@MainActor
final class StepperPresetField: NSView {
    let textField: NSTextField
    let stepper: NSStepper

    private let presets: [Double]
    private let fallbackValue: Double
    private let normalizeValue: (Double) -> Double

    var value: Double {
        get {
            let trimmed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return normalizeValue(Double(trimmed) ?? fallbackValue)
        }
        set {
            applyValue(newValue)
        }
    }

    init(
        labelText: String,
        minValue: Double,
        maxValue: Double,
        initialValue: Double,
        presets: [Double],
        fallbackValue: Double,
        presetTitles: [String]? = nil,
        trailingNote: String? = nil,
        accessibilityIdentifier: String? = nil,
        normalize: ((Double) -> Double)? = nil
    ) {
        self.presets = presets
        self.fallbackValue = fallbackValue
        normalizeValue = normalize ?? { min(max($0, minValue), maxValue).rounded() }

        textField = NSTextField(string: "\(Int(initialValue.rounded()))")
        textField.alignment = .center
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.widthAnchor.constraint(equalToConstant: 48).isActive = true
        if let accessibilityIdentifier {
            textField.setAccessibilityIdentifier(accessibilityIdentifier)
        }

        stepper = NSStepper()
        stepper.minValue = minValue
        stepper.maxValue = maxValue
        stepper.increment = 1
        stepper.integerValue = Int(initialValue.rounded())

        super.init(frame: .zero)

        textField.target = self
        textField.action = #selector(textFieldChanged)
        stepper.target = self
        stepper.action = #selector(stepperChanged)

        var views: [NSView] = []
        if !labelText.isEmpty {
            views.append(UIComponentFactory.label(labelText))
        }
        views.append(contentsOf: [textField, stepper])
        views.append(contentsOf: makePresetButtons(titles: presetTitles))
        if let trailingNote {
            views.append(UIComponentFactory.noteLabel(trailingNote, wrapping: false))
        }

        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        applyValue(initialValue)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func makePresetButtons(titles: [String]?) -> [NSButton] {
        presets.enumerated().map { index, preset in
            let title: String = if let titles, titles.indices.contains(index) {
                titles[index]
            } else {
                Int(preset.rounded()).description
            }
            return UIComponentFactory.roundedSmallButton(
                title: title,
                target: self,
                action: #selector(presetClicked(_:)),
                tag: index
            )
        }
    }

    private func applyValue(_ newValue: Double) {
        let rounded = Int(normalizeValue(newValue).rounded())
        textField.stringValue = rounded.description
        stepper.integerValue = rounded
    }

    @objc
    private func textFieldChanged() {
        applyValue(value)
    }

    @objc
    private func stepperChanged() {
        value = stepper.doubleValue
    }

    @objc
    private func presetClicked(_ sender: NSButton) {
        let index = sender.tag
        guard presets.indices.contains(index) else { return }
        value = presets[index]
    }
}
