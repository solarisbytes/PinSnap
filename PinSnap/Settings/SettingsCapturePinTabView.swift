import Cocoa

@MainActor
final class SettingsCapturePinTabView: NSView {
    private let delayInput = StepperPresetField(
        labelText: "",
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
    private let defaultShadowSwitch = SettingsFormSupport.makeSwitch()
    private let cornerRadiusInput = StepperPresetField(
        labelText: "",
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
    private let hdrCaptureSwitch = SettingsFormSupport.makeSwitch()

    var hdrCaptureEnabled: Bool {
        get { hdrCaptureSwitch.state == .on }
        set { hdrCaptureSwitch.state = newValue ? .on : .off }
    }

    var hdrCaptureControlEnabled: Bool {
        hdrCaptureSwitch.isEnabled
    }

    var whiteboardPreferences: WhiteboardPreferences {
        get {
            let raw = whiteboardBgPopUp.selectedItem?.representedObject as? String
            let hex = raw ?? WhiteboardPreferences.defaultBackgroundHex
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
            UIComponentFactory.selectPopupItem(
                whiteboardBgPopUp,
                rawValue: norm.backgroundColorHex
            )
            whiteboardWidthField.stringValue = "\(norm.defaultWidth)"
            whiteboardHeightField.stringValue = "\(norm.defaultHeight)"
        }
    }

    var delayedCaptureSeconds: Int {
        get { Int(delayInput.value) }
        set { delayInput.value = Double(newValue) }
    }

    var defaultPinShadowEnabled: Bool {
        get { defaultShadowSwitch.state == .on }
        set { defaultShadowSwitch.state = newValue ? .on : .off }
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
        let stack = SettingsFormSupport.makeFormStack(
            in: self,
            spacing: SettingsDesignSystem.sectionSpacing,
            inset: 18,
            scrollable: true
        )

        SettingsFormSupport.addFullWidth(buildCaptureSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildPinSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildWhiteboardSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildIgnoredAppsSection(), to: stack)
    }

    private func buildCaptureSection() -> NSStackView {
        let card = SettingsCardView()

        let delayRow = SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.delayedSeconds"),
            subtitle: L10n.tr("settings.capturePin.delayedNote"),
            trailing: delayInput
        )
        card.addRow(delayRow)

        let systemSupportsHDR = HDRCaptureEligibility.isSystemSupported(
            osMajorVersion: HDRCaptureEligibility.currentOSMajorVersion,
            isAppleSilicon: HDRCaptureEligibility.currentIsAppleSilicon
        )
        hdrCaptureSwitch.isEnabled = systemSupportsHDR
        let hdrRow = SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.hdrCapture"),
            subtitle: systemSupportsHDR
                ? L10n.tr("settings.capturePin.hdrCaptureNote")
                : L10n.tr("settings.capturePin.hdrCaptureUnavailableNote"),
            trailing: hdrCaptureSwitch
        )
        card.addRow(hdrRow)

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.capture"),
            symbol: "camera.viewfinder",
            card: card
        )
    }

    private func buildPinSection() -> NSStackView {
        let card = SettingsCardView()

        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.defaultShadow"),
            trailing: defaultShadowSwitch
        ))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.defaultCornerRadius"),
            subtitle: L10n.tr("settings.capturePin.defaultCornerRadius.unit"),
            trailing: cornerRadiusInput
        ))

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.pin"),
            symbol: "pin",
            card: card
        )
    }

    private func buildWhiteboardSection() -> NSStackView {
        let card = SettingsCardView()

        UIComponentFactory.configurePopup(
            whiteboardBgPopUp,
            options: WhiteboardBackgroundPreset.allCases.map { ($0.displayTitle, $0.rawValue) },
            target: nil,
            action: nil,
            controlSize: .regular
        )
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("whiteboard.label.preset"),
            trailing: whiteboardBgPopUp
        ))

        whiteboardWidthField.alignment = .center
        whiteboardHeightField.alignment = .center
        whiteboardWidthField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        whiteboardHeightField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        whiteboardWidthField.translatesAutoresizingMaskIntoConstraints = false
        whiteboardHeightField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            whiteboardWidthField.widthAnchor.constraint(equalToConstant: 64),
            whiteboardHeightField.widthAnchor.constraint(equalToConstant: 64)
        ])
        let sizeControl = UIComponentFactory.row([
            whiteboardWidthField,
            UIComponentFactory.label("×", fontSize: 12, weight: .regular, color: .secondaryLabelColor),
            whiteboardHeightField
        ], spacing: 6)
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("whiteboard.label.size"),
            trailing: sizeControl
        ))

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.whiteboard"),
            symbol: "rectangle.on.rectangle",
            card: card
        )
    }

    private func buildIgnoredAppsSection() -> NSStackView {
        let card = SettingsCardView()

        let editorFrame = SettingsThemedView(
            cornerRadius: 6,
            borderWidth: 0.5,
            backgroundColor: { .textBackgroundColor },
            borderColor: { NSColor.separatorColor.withAlphaComponent(0.5) }
        )
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        editorFrame.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: editorFrame.leadingAnchor, constant: 1),
            scrollView.trailingAnchor.constraint(equalTo: editorFrame.trailingAnchor, constant: -1),
            scrollView.topAnchor.constraint(equalTo: editorFrame.topAnchor, constant: 1),
            scrollView.bottomAnchor.constraint(equalTo: editorFrame.bottomAnchor, constant: -1)
        ])

        ignoredTextView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        ignoredTextView.isRichText = false
        ignoredTextView.isAutomaticDashSubstitutionEnabled = false
        ignoredTextView.isAutomaticQuoteSubstitutionEnabled = false
        ignoredTextView.isAutomaticSpellingCorrectionEnabled = false
        ignoredTextView.isAutomaticTextReplacementEnabled = false
        ignoredTextView.textContainerInset = NSSize(width: 6, height: 6)
        scrollView.documentView = ignoredTextView

        let note = UIComponentFactory.noteLabel(L10n.tr("settings.capturePin.ignoredBundleIDs"))
        let content = NSStackView(views: [note, editorFrame])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        NSLayoutConstraint.activate([
            editorFrame.heightAnchor.constraint(equalToConstant: 82),
            editorFrame.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        card.addRow(content)

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.ignoredApps"),
            symbol: "nosign",
            card: card
        )
    }
}
