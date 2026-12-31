import Cocoa

@MainActor
final class SettingsGeneralTabView: NSView {
    private let launchAtLoginSwitch = SettingsFormSupport.makeSwitch()
    private let launchStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let openLoginItemsButton = NSButton(
        title: L10n.tr("settings.general.openLoginItems"),
        target: nil,
        action: nil
    )
    private let autoCheckUpdatesSwitch = SettingsFormSupport.makeSwitch()
    private let languagePopUp = NSPopUpButton(frame: .zero, pullsDown: false)

    private let launchAtLoginService: LaunchAtLoginProviding
    private var isApplyingState = false

    var onAutoCheckUpdatesChanged: ((Bool) -> Void)?
    var onLanguageChanged: ((AppLanguage) -> Void)?

    var appLanguage: AppLanguage {
        get {
            let raw = languagePopUp.selectedItem?.representedObject as? String
            return raw.flatMap(AppLanguage.init(rawValue:)) ?? .system
        }
        set {
            UIComponentFactory.selectPopupItem(
                languagePopUp,
                rawValue: newValue.rawValue,
                fallbackFirst: true
            )
        }
    }

    var autoCheckUpdatesEnabled: Bool {
        get { autoCheckUpdatesSwitch.state == .on }
        set { autoCheckUpdatesSwitch.state = newValue ? .on : .off }
    }

    init(launchAtLoginService: LaunchAtLoginProviding) {
        self.launchAtLoginService = launchAtLoginService
        super.init(frame: .zero)
        buildUI()
        refreshLaunchAtLoginState()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func refreshLaunchAtLoginState() {
        applyLaunchAtLoginState(launchAtLoginService.state)
    }

    private func applyLaunchAtLoginState(_ state: LaunchAtLoginState) {
        isApplyingState = true
        defer { isApplyingState = false }
        launchAtLoginSwitch.state = state.isOn ? .on : .off
        launchAtLoginSwitch.isEnabled = state != .notFound
        switch state {
        case .requiresApproval:
            showLaunchStatus(state.statusDescription, color: .secondaryLabelColor)
            openLoginItemsButton.isHidden = false
        case .notFound:
            showLaunchStatus(state.statusDescription, color: .secondaryLabelColor)
            openLoginItemsButton.isHidden = true
        case .enabled, .disabled:
            clearLaunchStatus()
        }
    }

    private func showLaunchStatus(_ message: String, color: NSColor) {
        launchStatusLabel.stringValue = message
        launchStatusLabel.textColor = color
        launchStatusLabel.isHidden = false
    }

    private func clearLaunchStatus() {
        launchStatusLabel.stringValue = ""
        launchStatusLabel.isHidden = true
        openLoginItemsButton.isHidden = true
    }

    private func buildUI() {
        let form = SettingsFormSupport.makeScrollableForm()
        SettingsFormSupport.installScrollableForm(form, in: self)
        let stack = form.stack

        SettingsFormSupport.addFullWidth(buildApplicationSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildLanguageSection(), to: stack)
    }

    private func buildApplicationSection() -> NSStackView {
        let card = SettingsCardView()

        launchAtLoginSwitch.target = self
        launchAtLoginSwitch.action = #selector(launchAtLoginToggled(_:))
        UIComponentFactory.styleRoundedButton(openLoginItemsButton, controlSize: .small)
        openLoginItemsButton.target = self
        openLoginItemsButton.action = #selector(openLoginItemsClicked)

        launchStatusLabel.font = .systemFont(ofSize: 11.5)
        launchStatusLabel.textColor = .secondaryLabelColor
        launchStatusLabel.isHidden = true
        launchStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let launchText = NSStackView(views: [makeLabel(L10n.tr("settings.general.launchAtLogin")), launchStatusLabel])
        launchText.orientation = .vertical
        launchText.alignment = .leading
        launchText.spacing = 2

        let launchTrailing = UIComponentFactory.row([openLoginItemsButton, launchAtLoginSwitch], spacing: 8)
        let launchRow = SettingsFormSupport.makeRow(textContent: launchText, trailing: launchTrailing)
        launchAtLoginSwitch.setAccessibilityLabel(L10n.tr("settings.general.launchAtLogin"))
        card.addRow(launchRow)

        autoCheckUpdatesSwitch.target = self
        autoCheckUpdatesSwitch.action = #selector(autoCheckUpdatesToggled(_:))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.general.autoCheckUpdates"),
            trailing: autoCheckUpdatesSwitch
        ))

        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.app"), card: card)
    }

    private func buildLanguageSection() -> NSStackView {
        let card = SettingsCardView()
        UIComponentFactory.configurePopup(
            languagePopUp,
            options: AppLanguage.allCases.map { ($0.displayTitle, $0.rawValue) },
            target: self,
            action: #selector(languageChanged),
            controlSize: .regular
        )
        languagePopUp.setAccessibilityLabel(L10n.tr("settings.language.label"))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.language.label"),
            trailing: languagePopUp
        ))
        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.language"), card: card)
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .labelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    @objc
    private func launchAtLoginToggled(_ sender: NSSwitch) {
        guard !isApplyingState else { return }
        let desired = sender.state == .on
        do {
            let next = try launchAtLoginService.setEnabled(desired)
            applyLaunchAtLoginState(next)
        } catch {
            refreshLaunchAtLoginState()
            showLaunchStatus(
                L10n.format("settings.general.launchAtLogin.error", error.localizedDescription),
                color: .systemRed
            )
            openLoginItemsButton.isHidden = true
        }
    }

    @objc
    private func openLoginItemsClicked() {
        launchAtLoginService.openLoginItemsSettings()
    }

    @objc
    private func autoCheckUpdatesToggled(_ sender: NSSwitch) {
        guard !isApplyingState else { return }
        onAutoCheckUpdatesChanged?(sender.state == .on)
    }

    @objc
    private func languageChanged() {
        guard !isApplyingState else { return }
        onLanguageChanged?(appLanguage)
    }
}
