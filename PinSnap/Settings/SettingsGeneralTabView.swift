import Cocoa

@MainActor
final class SettingsGeneralTabView: NSView {
    private let launchAtLoginCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.general.launchAtLogin"),
        target: nil,
        action: nil
    )
    private let launchStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let openLoginItemsButton = NSButton(
        title: L10n.tr("settings.general.openLoginItems"),
        target: nil,
        action: nil
    )
    private let magnifierCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.general.magnifier"),
        target: nil,
        action: nil
    )
    private let windowSnappingCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.general.windowSnapping"),
        target: nil,
        action: nil
    )
    private let copyAsFileCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.general.copyAsFile"),
        target: nil,
        action: nil
    )
    private let autoCheckUpdatesCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.general.autoCheckUpdates"),
        target: nil,
        action: nil
    )
    private let languagePopUp = NSPopUpButton(frame: .zero, pullsDown: false)

    private let launchAtLoginService: LaunchAtLoginProviding
    var onStatusMessage: ((String) -> Void)?

    var appLanguage: AppLanguage {
        get {
            let idx = languagePopUp.indexOfSelectedItem
            let all = AppLanguage.allCases
            return (idx >= 0 && idx < all.count) ? all[idx] : .system
        }
        set {
            if let idx = AppLanguage.allCases.firstIndex(of: newValue) {
                languagePopUp.selectItem(at: idx)
            }
        }
    }

    var magnifierEnabled: Bool {
        get { magnifierCheckbox.state == .on }
        set { magnifierCheckbox.state = newValue ? .on : .off }
    }

    var windowSnappingEnabled: Bool {
        get { windowSnappingCheckbox.state == .on }
        set { windowSnappingCheckbox.state = newValue ? .on : .off }
    }

    var copyAsFileEnabled: Bool {
        get { copyAsFileCheckbox.state == .on }
        set { copyAsFileCheckbox.state = newValue ? .on : .off }
    }

    var autoCheckUpdatesEnabled: Bool {
        get { autoCheckUpdatesCheckbox.state == .on }
        set { autoCheckUpdatesCheckbox.state = newValue ? .on : .off }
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
        let state = launchAtLoginService.state
        launchAtLoginCheckbox.state = state.isOn ? .on : .off
        launchAtLoginCheckbox.isEnabled = state != .notFound
        launchStatusLabel.stringValue = state.statusDescription
        launchStatusLabel.textColor = state == .requiresApproval ? .systemOrange : .secondaryLabelColor
        openLoginItemsButton.isHidden = state != .requiresApproval
    }

    private func buildUI() {
        let stack = SettingsFormSupport.makeFormStack(in: self)

        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(launchAtLoginToggled(_:))
        stack.addArrangedSubview(launchAtLoginCheckbox)

        launchStatusLabel.font = .systemFont(ofSize: 11)
        openLoginItemsButton.bezelStyle = .rounded
        openLoginItemsButton.controlSize = .small
        openLoginItemsButton.target = self
        openLoginItemsButton.action = #selector(openLoginItemsClicked)
        let statusRow = NSStackView(views: [launchStatusLabel, openLoginItemsButton])
        statusRow.orientation = .horizontal
        statusRow.spacing = 8
        stack.addArrangedSubview(statusRow)

        SettingsFormSupport.addFullWidth(UIComponentFactory.horizontalBoxSeparator(), to: stack)

        stack.addArrangedSubview(magnifierCheckbox)
        stack.addArrangedSubview(windowSnappingCheckbox)
        stack.addArrangedSubview(copyAsFileCheckbox)

        let cacheNote = UIComponentFactory.noteLabel(L10n.tr("settings.general.copyAsFileNote"))
        SettingsFormSupport.addFullWidth(cacheNote, to: stack)

        stack.addArrangedSubview(autoCheckUpdatesCheckbox)

        for lang in AppLanguage.allCases {
            languagePopUp.addItem(withTitle: lang.displayTitle)
        }
        stack.addArrangedSubview(SettingsFormSupport.popUpRow(L10n.tr("settings.language.label"), popUp: languagePopUp))
    }

    @objc
    private func launchAtLoginToggled(_ sender: NSButton) {
        let desired = sender.state == .on
        do {
            let next = try launchAtLoginService.setEnabled(desired)
            launchAtLoginCheckbox.state = next.isOn ? .on : .off
            launchStatusLabel.stringValue = next.statusDescription
            launchStatusLabel.textColor = next == .requiresApproval ? .systemOrange : .secondaryLabelColor
            openLoginItemsButton.isHidden = next != .requiresApproval
            if next == .requiresApproval {
                onStatusMessage?(L10n.tr("settings.general.loginApproval"))
            } else {
                onStatusMessage?("")
            }
        } catch {
            refreshLaunchAtLoginState()
            onStatusMessage?(L10n.format("settings.general.launchAtLogin.error", error.localizedDescription))
        }
    }

    @objc
    private func openLoginItemsClicked() {
        launchAtLoginService.openLoginItemsSettings()
    }
}
