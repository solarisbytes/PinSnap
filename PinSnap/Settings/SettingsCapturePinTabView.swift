import Cocoa

@MainActor
final class SettingsCapturePinTabView: NSView {
    private let delayInput = StepperPresetField(
        labelText: L10n.tr("settings.capturePin.delayedSeconds"),
        minValue: 1,
        maxValue: 15,
        initialValue: 3,
        presets: [3, 5],
        fallbackValue: 3,
        presetTitles: [
            L10n.tr("settings.capturePin.delayedSeconds.3"),
            L10n.tr("settings.capturePin.delayedSeconds.5")
        ],
        trailingNote: L10n.tr("settings.capturePin.delayedSeconds.custom")
    )
    private let defaultShadowCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.capturePin.defaultShadow"),
        target: nil,
        action: nil
    )
    private let cornerRadiusInput = StepperPresetField(
        labelText: L10n.tr("settings.capturePin.defaultCornerRadius"),
        minValue: Double(PinGeometry.minCornerRadius),
        maxValue: Double(PinGeometry.maxCornerRadius),
        initialValue: Double(PinGeometry.defaultCornerRadius),
        presets: [0, 8, 12],
        fallbackValue: Double(PinGeometry.defaultCornerRadius),
        accessibilityIdentifier: "settings.defaultPinCornerRadius",
        normalize: { Double(PinGeometry.clampedCornerRadius(CGFloat($0))).rounded() }
    )
    private let whiteboardBgPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let whiteboardWidthField = NSTextField(string: "\(WhiteboardPreferences.defaultWidthValue)")
    private let whiteboardHeightField = NSTextField(string: "\(WhiteboardPreferences.defaultHeightValue)")
    private let ignoredTextView = NSTextView()
    private let hdrCaptureCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.capturePin.hdrCapture"),
        target: nil,
        action: nil
    )

    var hdrCaptureEnabled: Bool {
        get { hdrCaptureCheckbox.state == .on }
        set { hdrCaptureCheckbox.state = newValue ? .on : .off }
    }

    var hdrCaptureControlEnabled: Bool {
        hdrCaptureCheckbox.isEnabled
    }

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
        get { Int(delayInput.value) }
        set { delayInput.value = Double(newValue) }
    }

    var defaultPinShadowEnabled: Bool {
        get { defaultShadowCheckbox.state == .on }
        set { defaultShadowCheckbox.state = newValue ? .on : .off }
    }

    var defaultPinCornerRadius: CGFloat {
        get { CGFloat(cornerRadiusInput.value) }
        set { cornerRadiusInput.value = Double(newValue) }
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
        let stack = SettingsFormSupport.makeFormStack(in: self, scrollable: true)

        stack.addArrangedSubview(delayInput)
        SettingsFormSupport.addFullWidth(
            UIComponentFactory.noteLabel(L10n.tr("settings.capturePin.delayedNote")),
            to: stack
        )

        stack.addArrangedSubview(defaultShadowCheckbox)
        let systemSupportsHDR = HDRCaptureEligibility.isSystemSupported(
            osMajorVersion: HDRCaptureEligibility.currentOSMajorVersion,
            isAppleSilicon: HDRCaptureEligibility.currentIsAppleSilicon
        )
        hdrCaptureCheckbox.isEnabled = systemSupportsHDR
        stack.addArrangedSubview(hdrCaptureCheckbox)
        SettingsFormSupport.addFullWidth(
            UIComponentFactory.noteLabel(
                systemSupportsHDR
                    ? L10n.tr("settings.capturePin.hdrCaptureNote")
                    : L10n.tr("settings.capturePin.hdrCaptureUnavailableNote")
            ),
            to: stack
        )
        stack.addArrangedSubview(cornerRadiusInput)
        SettingsFormSupport.addFullWidth(
            UIComponentFactory.noteLabel(L10n.tr("settings.capturePin.defaultCornerRadius.unit")),
            to: stack
        )
        stack.addArrangedSubview(buildWhiteboardRow())

        stack.addArrangedSubview(UIComponentFactory.label(L10n.tr("settings.capturePin.ignoredBundleIDs")))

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
            scrollView.heightAnchor.constraint(equalToConstant: 110),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func buildWhiteboardRow() -> NSStackView {
        for preset in WhiteboardBackgroundPreset.allCases {
            whiteboardBgPopUp.addItem(withTitle: preset.displayTitle)
        }
        whiteboardWidthField.alignment = .center
        whiteboardHeightField.alignment = .center
        whiteboardWidthField.translatesAutoresizingMaskIntoConstraints = false
        whiteboardHeightField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            whiteboardWidthField.widthAnchor.constraint(equalToConstant: 56),
            whiteboardHeightField.widthAnchor.constraint(equalToConstant: 56)
        ])
        let row = NSStackView(views: [
            UIComponentFactory.label(L10n.tr("whiteboard.label.preset")),
            whiteboardBgPopUp,
            UIComponentFactory.label(L10n.tr("whiteboard.label.size")),
            whiteboardWidthField,
            NSTextField(labelWithString: "×"),
            whiteboardHeightField
        ])
        row.orientation = .horizontal
        row.spacing = 6
        return row
    }
}
