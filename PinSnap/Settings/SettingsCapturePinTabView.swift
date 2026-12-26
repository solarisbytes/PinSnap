import Cocoa

@MainActor
final class SettingsCapturePinTabView: NSView {
    private let delayField = NSTextField(string: "3")
    private let delayStepper = NSStepper()
    private let defaultShadowCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.capturePin.defaultShadow"),
        target: nil,
        action: nil
    )
    private let cornerRadiusField = NSTextField(string: "\(Int(PinGeometry.defaultCornerRadius))")
    private let cornerRadiusStepper = NSStepper()
    private let whiteboardBgPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let whiteboardWidthField = NSTextField(string: "\(WhiteboardPreferences.defaultWidthValue)")
    private let whiteboardHeightField = NSTextField(string: "\(WhiteboardPreferences.defaultHeightValue)")
    private let ignoredTextView = NSTextView()

    var whiteboardPreferences: WhiteboardPreferences {
        get {
            let idx = whiteboardBgPopUp.indexOfSelectedItem
            let presets = WhiteboardBackgroundPreset.allCases
            let hex = (idx >= 0 && idx < presets.count)
                ? presets[idx].rawValue
                : WhiteboardPreferences.defaultBackgroundHex
            let width = Int(whiteboardWidthField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            let height = Int(whiteboardHeightField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            return WhiteboardPreferences.normalized(backgroundColorHex: hex, width: width, height: height)
        }
        set {
            let norm = WhiteboardPreferences.normalized(
                backgroundColorHex: newValue.backgroundColorHex,
                width: newValue.defaultWidth,
                height: newValue.defaultHeight
            )
            let presets = WhiteboardBackgroundPreset.allCases
            if let idx = presets.firstIndex(where: { $0.rawValue == norm.backgroundColorHex }) {
                whiteboardBgPopUp.selectItem(at: idx)
            }
            whiteboardWidthField.stringValue = "\(norm.defaultWidth)"
            whiteboardHeightField.stringValue = "\(norm.defaultHeight)"
        }
    }

    var delayedCaptureSeconds: Int {
        get {
            let value = Int(delayField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 3
            return min(max(value, 1), 15)
        }
        set {
            let clamped = min(max(newValue, 1), 15)
            delayField.stringValue = "\(clamped)"
            delayStepper.integerValue = clamped
        }
    }

    var defaultPinShadowEnabled: Bool {
        get { defaultShadowCheckbox.state == .on }
        set { defaultShadowCheckbox.state = newValue ? .on : .off }
    }

    var defaultPinCornerRadius: CGFloat {
        get {
            let raw = Double(cornerRadiusField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
                ?? Double(PinGeometry.defaultCornerRadius)
            return PinGeometry.clampedCornerRadius(CGFloat(raw)).rounded()
        }
        set {
            let clamped = PinGeometry.clampedCornerRadius(newValue).rounded()
            let intValue = Int(clamped)
            cornerRadiusField.stringValue = "\(intValue)"
            cornerRadiusStepper.integerValue = intValue
        }
    }

    var ignoredBundleIDs: [String] {
        get {
            let lines = ignoredTextView.string.components(separatedBy: .newlines)
            return ShortcutStore.normalizeBundleIdentifiers(lines)
        }
        set {
            ignoredTextView.string = newValue.joined(separator: "\n")
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func buildUI() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(buildDelayRow())
        let delayNote = NSTextField(
            wrappingLabelWithString: L10n.tr("settings.capturePin.delayedNote")
        )
        delayNote.font = .systemFont(ofSize: 11)
        delayNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(delayNote)

        stack.addArrangedSubview(defaultShadowCheckbox)
        stack.addArrangedSubview(buildCornerRadiusRow())
        let radiusNote = NSTextField(
            wrappingLabelWithString: L10n.tr("settings.capturePin.defaultCornerRadius.unit")
        )
        radiusNote.font = .systemFont(ofSize: 11)
        radiusNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(radiusNote)
        stack.addArrangedSubview(buildWhiteboardRow())

        let ignoreTitle = NSTextField(labelWithString: L10n.tr("settings.capturePin.ignoredBundleIDs"))
        ignoreTitle.font = .systemFont(ofSize: 12, weight: .medium)
        stack.addArrangedSubview(ignoreTitle)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        ignoredTextView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        ignoredTextView.isRichText = false
        ignoredTextView.isAutomaticDashSubstitutionEnabled = false
        ignoredTextView.isAutomaticQuoteSubstitutionEnabled = false
        ignoredTextView.isAutomaticSpellingCorrectionEnabled = false
        ignoredTextView.isAutomaticTextReplacementEnabled = false
        scrollView.documentView = ignoredTextView
        stack.addArrangedSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.heightAnchor.constraint(equalToConstant: 110)
        ])

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            delayNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            radiusNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func buildWhiteboardRow() -> NSStackView {
        let bgLabel = NSTextField(labelWithString: L10n.tr("whiteboard.label.preset"))
        bgLabel.font = .systemFont(ofSize: 12, weight: .medium)
        for preset in WhiteboardBackgroundPreset.allCases {
            whiteboardBgPopUp.addItem(withTitle: preset.displayTitle)
        }
        let sizeLabel = NSTextField(labelWithString: L10n.tr("whiteboard.label.size"))
        sizeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        let timesLabel = NSTextField(labelWithString: "×")
        whiteboardWidthField.alignment = .center
        whiteboardHeightField.alignment = .center
        whiteboardWidthField.translatesAutoresizingMaskIntoConstraints = false
        whiteboardHeightField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            whiteboardWidthField.widthAnchor.constraint(equalToConstant: 56),
            whiteboardHeightField.widthAnchor.constraint(equalToConstant: 56)
        ])
        let row = NSStackView(views: [
            bgLabel, whiteboardBgPopUp, sizeLabel, whiteboardWidthField, timesLabel, whiteboardHeightField
        ])
        row.orientation = .horizontal
        row.spacing = 6
        return row
    }

    private func buildDelayRow() -> NSStackView {
        let label = NSTextField(labelWithString: L10n.tr("settings.capturePin.delayedSeconds"))
        label.font = .systemFont(ofSize: 12, weight: .medium)

        delayField.alignment = .center
        delayField.translatesAutoresizingMaskIntoConstraints = false
        delayField.widthAnchor.constraint(equalToConstant: 48).isActive = true
        delayField.target = self
        delayField.action = #selector(delayFieldChanged)

        delayStepper.minValue = 1
        delayStepper.maxValue = 15
        delayStepper.increment = 1
        delayStepper.integerValue = 3
        delayStepper.target = self
        delayStepper.action = #selector(delayStepperChanged)

        let preset3 = makePresetButton(title: L10n.tr("settings.capturePin.delayedSeconds.3"), tag: 3)
        let preset5 = makePresetButton(title: L10n.tr("settings.capturePin.delayedSeconds.5"), tag: 5)
        let unitLabel = NSTextField(labelWithString: L10n.tr("settings.capturePin.delayedSeconds.custom"))
        unitLabel.font = .systemFont(ofSize: 11)
        unitLabel.textColor = .secondaryLabelColor

        let row = NSStackView(views: [label, delayField, delayStepper, preset3, preset5, unitLabel])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func buildCornerRadiusRow() -> NSStackView {
        let label = NSTextField(labelWithString: L10n.tr("settings.capturePin.defaultCornerRadius"))
        label.font = .systemFont(ofSize: 12, weight: .medium)

        cornerRadiusField.alignment = .center
        cornerRadiusField.setAccessibilityIdentifier("settings.defaultPinCornerRadius")
        cornerRadiusField.translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusField.widthAnchor.constraint(equalToConstant: 48).isActive = true
        cornerRadiusField.target = self
        cornerRadiusField.action = #selector(cornerRadiusFieldChanged)

        cornerRadiusStepper.minValue = Double(PinGeometry.minCornerRadius)
        cornerRadiusStepper.maxValue = Double(PinGeometry.maxCornerRadius)
        cornerRadiusStepper.increment = 1
        cornerRadiusStepper.integerValue = Int(PinGeometry.defaultCornerRadius)
        cornerRadiusStepper.target = self
        cornerRadiusStepper.action = #selector(cornerRadiusStepperChanged)

        let preset0 = makeCornerRadiusPresetButton(title: "0", tag: 0)
        let preset8 = makeCornerRadiusPresetButton(title: "8", tag: 8)
        let preset12 = makeCornerRadiusPresetButton(title: "12", tag: 12)

        let row = NSStackView(views: [
            label,
            cornerRadiusField,
            cornerRadiusStepper,
            preset0,
            preset8,
            preset12
        ])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func makeCornerRadiusPresetButton(title: String, tag: Int) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(cornerRadiusPresetClicked(_:)))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.tag = tag
        return button
    }

    @objc
    private func cornerRadiusFieldChanged() {
        defaultPinCornerRadius = defaultPinCornerRadius
    }

    @objc
    private func cornerRadiusStepperChanged() {
        defaultPinCornerRadius = CGFloat(cornerRadiusStepper.integerValue)
    }

    @objc
    private func cornerRadiusPresetClicked(_ sender: NSButton) {
        defaultPinCornerRadius = CGFloat(sender.tag)
    }

    private func makePresetButton(title: String, tag: Int) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(delayPresetClicked(_:)))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.tag = tag
        return button
    }

    @objc
    private func delayFieldChanged() {
        delayedCaptureSeconds = delayedCaptureSeconds
    }

    @objc
    private func delayStepperChanged() {
        delayedCaptureSeconds = delayStepper.integerValue
    }

    @objc
    private func delayPresetClicked(_ sender: NSButton) {
        delayedCaptureSeconds = sender.tag
    }
}
