import Cocoa

@MainActor
final class SettingsCapturePinTabView: NSView, NSTextFieldDelegate {
    private let delayInput = StepperPresetField(
        labelText: "",
        minValue: 1,
        maxValue: 15,
        initialValue: 3,
        presets: [],
        fallbackValue: 3,
        accessibilityIdentifier: "settings.delayedCaptureSeconds"
    )
    private let hdrCaptureSwitch = SettingsFormSupport.makeSwitch()
    private let magnifierSwitch = SettingsFormSupport.makeSwitch()
    private let windowSnappingSwitch = SettingsFormSupport.makeSwitch()
    private let copyAsFileSwitch = SettingsFormSupport.makeSwitch()
    private let defaultShadowSwitch = SettingsFormSupport.makeSwitch()
    private let cornerRadiusSlider = NSSlider(
        value: Double(PinGeometry.defaultCornerRadius),
        minValue: 0,
        maxValue: 32,
        target: nil,
        action: nil
    )
    private let cornerRadiusValueLabel = SettingsFormSupport.makeValueLabel()
    let whiteboardBgPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let whiteboardWidthField = NSTextField(string: "\(WhiteboardPreferences.defaultWidthValue)")
    let whiteboardHeightField = NSTextField(string: "\(WhiteboardPreferences.defaultHeightValue)")
    let whiteboardSizeErrorLabel = NSTextField(wrappingLabelWithString: "")
    var lastValidWhiteboardPreferences = WhiteboardPreferences.default

    var isApplyingState = false

    var onDelayedCaptureChanged: ((Int) -> Void)?
    var onHDRCaptureChanged: ((Bool) -> Void)?
    var onMagnifierChanged: ((Bool) -> Void)?
    var onWindowSnappingChanged: ((Bool) -> Void)?
    var onCopyAsFileChanged: ((Bool) -> Void)?
    var onDefaultPinShadowChanged: ((Bool) -> Void)?
    var onDefaultPinCornerRadiusChanged: ((CGFloat) -> Void)?
    var onWhiteboardPreferencesChanged: ((WhiteboardPreferences) -> Void)?

    var hdrCaptureEnabled: Bool {
        get { hdrCaptureSwitch.state == .on }
        set { hdrCaptureSwitch.state = newValue ? .on : .off }
    }

    var hdrCaptureControlEnabled: Bool {
        hdrCaptureSwitch.isEnabled
    }

    var magnifierEnabled: Bool {
        get { magnifierSwitch.state == .on }
        set { magnifierSwitch.state = newValue ? .on : .off }
    }

    var windowSnappingEnabled: Bool {
        get { windowSnappingSwitch.state == .on }
        set { windowSnappingSwitch.state = newValue ? .on : .off }
    }

    var copyAsFileEnabled: Bool {
        get { copyAsFileSwitch.state == .on }
        set { copyAsFileSwitch.state = newValue ? .on : .off }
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
            UIComponentFactory.selectPopupItem(whiteboardBgPopUp, rawValue: norm.backgroundColorHex)
            whiteboardWidthField.stringValue = "\(norm.defaultWidth)"
            whiteboardHeightField.stringValue = "\(norm.defaultHeight)"
            lastValidWhiteboardPreferences = norm
            clearWhiteboardError()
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
        get { CGFloat(cornerRadiusSlider.doubleValue.rounded()) }
        set {
            cornerRadiusSlider.doubleValue = Double(PinGeometry.clampedCornerRadius(newValue).rounded())
            updateCornerRadiusLabel()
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
        let form = SettingsFormSupport.makeScrollableForm()
        SettingsFormSupport.installScrollableForm(form, in: self)
        let stack = form.stack

        SettingsFormSupport.addFullWidth(buildCaptureSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildPinSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildWhiteboardSection(), to: stack)
    }

    private func buildCaptureSection() -> NSStackView {
        let card = SettingsCardView()
        card.addRow(makeDelayRow())
        card.addRow(makeHDRRow())
        addSwitchRow(
            to: card,
            switchControl: magnifierSwitch,
            title: L10n.tr("settings.general.magnifier")
        )
        addSwitchRow(
            to: card,
            switchControl: windowSnappingSwitch,
            title: L10n.tr("settings.general.windowSnapping")
        )
        addSwitchRow(
            to: card,
            switchControl: copyAsFileSwitch,
            title: L10n.tr("settings.general.copyAsFile"),
            subtitle: L10n.tr("settings.general.copyAsFileNote")
        )
        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.capture"), card: card)
    }

    private func makeDelayRow() -> NSView {
        delayInput.onValueChanged = { [weak self] _ in
            guard let self, !isApplyingState else { return }
            onDelayedCaptureChanged?(delayedCaptureSeconds)
        }
        delayInput.textField.setAccessibilityLabel(L10n.tr("settings.capturePin.delayedSeconds"))
        let unitLabel = UIComponentFactory.label(
            L10n.tr("settings.unit.seconds"),
            fontSize: 12,
            weight: .regular,
            color: .secondaryLabelColor
        )
        unitLabel.setContentHuggingPriority(.required, for: .horizontal)
        unitLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let delayTrailing = UIComponentFactory.row([delayInput, unitLabel], spacing: 6)
        return SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.delayedSeconds"),
            subtitle: L10n.tr("settings.capturePin.delayedNote"),
            trailing: delayTrailing
        )
    }

    private func makeHDRRow() -> NSView {
        let systemSupportsHDR = HDRCaptureEligibility.isSystemSupported(
            osMajorVersion: HDRCaptureEligibility.currentOSMajorVersion,
            isAppleSilicon: HDRCaptureEligibility.currentIsAppleSilicon
        )
        hdrCaptureSwitch.isEnabled = systemSupportsHDR
        hdrCaptureSwitch.target = self
        hdrCaptureSwitch.action = #selector(switchChanged(_:))
        let subtitle = systemSupportsHDR
            ? L10n.tr("settings.capturePin.hdrCaptureNote")
            : L10n.tr("settings.capturePin.hdrCaptureUnavailableNote")
        return SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.hdrCapture"),
            subtitle: subtitle,
            trailing: hdrCaptureSwitch
        )
    }

    private func addSwitchRow(
        to card: SettingsCardView,
        switchControl: NSSwitch,
        title: String,
        subtitle: String? = nil
    ) {
        switchControl.target = self
        switchControl.action = #selector(switchChanged(_:))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: title,
            subtitle: subtitle,
            trailing: switchControl
        ))
    }

    private func buildPinSection() -> NSStackView {
        let card = SettingsCardView()

        defaultShadowSwitch.target = self
        defaultShadowSwitch.action = #selector(switchChanged(_:))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.defaultShadow"),
            trailing: defaultShadowSwitch
        ))

        cornerRadiusSlider.target = self
        cornerRadiusSlider.action = #selector(cornerRadiusChanged)
        cornerRadiusSlider.isContinuous = true
        cornerRadiusSlider.translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusSlider.widthAnchor.constraint(equalToConstant: 148).isActive = true
        cornerRadiusSlider.setAccessibilityLabel(L10n.tr("settings.capturePin.defaultCornerRadius"))
        cornerRadiusValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        updateCornerRadiusLabel()
        let radiusTrailing = UIComponentFactory.row([cornerRadiusSlider, cornerRadiusValueLabel], spacing: 8)
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.capturePin.defaultCornerRadius"),
            trailing: radiusTrailing
        ))

        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.pin"), card: card)
    }

    private func updateCornerRadiusLabel() {
        cornerRadiusValueLabel.stringValue = "\(Int(defaultPinCornerRadius)) pt"
    }

    @objc
    private func switchChanged(_ sender: NSSwitch) {
        guard !isApplyingState else { return }
        if sender === hdrCaptureSwitch {
            onHDRCaptureChanged?(sender.state == .on)
        } else if sender === magnifierSwitch {
            onMagnifierChanged?(sender.state == .on)
        } else if sender === windowSnappingSwitch {
            onWindowSnappingChanged?(sender.state == .on)
        } else if sender === copyAsFileSwitch {
            onCopyAsFileChanged?(sender.state == .on)
        } else if sender === defaultShadowSwitch {
            onDefaultPinShadowChanged?(sender.state == .on)
        }
    }

    @objc
    private func cornerRadiusChanged() {
        updateCornerRadiusLabel()
        guard !isApplyingState else { return }
        onDefaultPinCornerRadiusChanged?(defaultPinCornerRadius)
    }
}
