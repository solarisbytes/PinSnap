import Cocoa

@MainActor
final class SettingsGeneralTabView: NSView {
    private let launchAtLoginSwitch = SettingsFormSupport.makeSwitch()
    private let launchStatusPill = SettingsStatusPillView()
    private let openLoginItemsButton = NSButton(
        title: L10n.tr("settings.general.openLoginItems"),
        target: nil,
        action: nil
    )
    private let magnifierSwitch = SettingsFormSupport.makeSwitch()
    private let windowSnappingSwitch = SettingsFormSupport.makeSwitch()
    private let copyAsFileSwitch = SettingsFormSupport.makeSwitch()
    private let autoCheckUpdatesSwitch = SettingsFormSupport.makeSwitch()
    private let languagePopUp = NSPopUpButton(frame: .zero, pullsDown: false)

    private let mcpSwitch = SettingsFormSupport.makeSwitch()
    private let mcpPortField = NSTextField(string: "\(MCPPreferences.defaultPort)")
    private let mcpPortErrorLabel = UIComponentFactory.noteLabel("", fontSize: 11, color: .systemOrange)
    private let mcpStatusPill = SettingsStatusPillView()
    private let mcpRetryButton = NSButton(title: L10n.tr("settings.mcp.retry"), target: nil, action: nil)
    private let mcpPermissionPill = SettingsStatusPillView()
    private let mcpCopyButton = NSButton(title: L10n.tr("settings.mcp.copyConfig"), target: nil, action: nil)
    private let mcpRotateButton = NSButton(title: L10n.tr("settings.mcp.rotateToken"), target: nil, action: nil)
    private let mcpPermissionButton = NSButton(title: L10n.tr("settings.mcp.checkPermission"), target: nil, action: nil)

    var onCopyMCPConfig: (() -> Void)?
    var onRotateMCPToken: (() -> Void)?
    var onMCPPermissionCheck: (() -> Void)?
    var onMCPRetry: (() -> Void)?

    private var lastMCPStatusColor: NSColor = .tertiaryLabelColor
    private let launchAtLoginService: LaunchAtLoginProviding
    var onStatusMessage: ((String) -> Void)?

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

    var autoCheckUpdatesEnabled: Bool {
        get { autoCheckUpdatesSwitch.state == .on }
        set { autoCheckUpdatesSwitch.state = newValue ? .on : .off }
    }

    var mcpServerEnabled: Bool {
        get { mcpSwitch.state == .on }
        set { mcpSwitch.state = newValue ? .on : .off }
    }

    var mcpServerPort: Int {
        get {
            let text = mcpPortField.stringValue.trimmingCharacters(in: .whitespaces)
            return Int(text) ?? MCPPreferences.defaultPort
        }
        set { mcpPortField.stringValue = "\(newValue)" }
    }

    var isMCPPortValid: Bool {
        let text = mcpPortField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = Int(text) else { return false }
        return MCPPreferences.validPortRange.contains(port)
    }

    func showMCPPortValidationError() {
        mcpPortErrorLabel.stringValue = L10n.tr("settings.mcp.invalidPort")
        mcpPortErrorLabel.isHidden = false
    }

    func updateMCPStatus(
        text: String,
        screenRecordingGranted: Bool,
        isError: Bool = false,
        isListening: Bool? = nil
    ) {
        mcpStatusPill.text = text
        if isError {
            lastMCPStatusColor = .systemRed
        } else if mcpServerEnabled {
            let listening = isListening ?? text.contains("127.0.0.1")
            lastMCPStatusColor = listening ? .systemGreen : .systemOrange
        } else {
            lastMCPStatusColor = .tertiaryLabelColor
        }
        mcpStatusPill.dotColor = lastMCPStatusColor
        mcpRetryButton.isHidden = !isError

        mcpPermissionPill.text = screenRecordingGranted
            ? L10n.tr("settings.mcp.permissionGranted")
            : L10n.tr("settings.mcp.permissionMissing")
        mcpPermissionPill.dotColor = screenRecordingGranted ? .systemGreen : .systemOrange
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
        launchAtLoginSwitch.state = state.isOn ? .on : .off
        launchAtLoginSwitch.isEnabled = state != .notFound
        launchStatusPill.text = state.statusDescription
        launchStatusPill.dotColor = switch state {
        case .enabled: .systemGreen
        case .requiresApproval: .systemOrange
        case .disabled, .notFound: .tertiaryLabelColor
        }
        openLoginItemsButton.isHidden = state != .requiresApproval
    }

    private func buildUI() {
        let stack = SettingsFormSupport.makeFormStack(
            in: self,
            spacing: SettingsDesignSystem.sectionSpacing,
            inset: 18,
            scrollable: true
        )

        SettingsFormSupport.addFullWidth(buildSystemSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildCaptureSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildMCPSection(), to: stack)
    }

    private func buildSystemSection() -> NSStackView {
        let card = SettingsCardView()

        launchAtLoginSwitch.target = self
        launchAtLoginSwitch.action = #selector(launchAtLoginToggled(_:))
        UIComponentFactory.styleRoundedButton(openLoginItemsButton, controlSize: .small)
        openLoginItemsButton.target = self
        openLoginItemsButton.action = #selector(openLoginItemsClicked)

        let loginMetaRow = UIComponentFactory.row([launchStatusPill, openLoginItemsButton], spacing: 8)
        let loginContent = NSStackView(views: [
            SettingsFormSupport.makeSettingRow(
                title: L10n.tr("settings.general.launchAtLogin"),
                trailing: launchAtLoginSwitch
            ),
            loginMetaRow
        ])
        loginContent.orientation = .vertical
        loginContent.alignment = .leading
        loginContent.spacing = 6
        if let first = loginContent.arrangedSubviews.first {
            first.widthAnchor.constraint(equalTo: loginContent.widthAnchor).isActive = true
        }
        card.addRow(loginContent)

        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.general.autoCheckUpdates"),
            trailing: autoCheckUpdatesSwitch
        ))

        UIComponentFactory.configurePopup(
            languagePopUp,
            options: AppLanguage.allCases.map { ($0.displayTitle, $0.rawValue) },
            target: nil,
            action: nil,
            controlSize: .regular
        )
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.language.label"),
            trailing: languagePopUp
        ))

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.system"),
            symbol: "power",
            card: card
        )
    }

    private func buildCaptureSection() -> NSStackView {
        let card = SettingsCardView()

        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.general.magnifier"),
            trailing: magnifierSwitch
        ))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.general.windowSnapping"),
            trailing: windowSnappingSwitch
        ))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.general.copyAsFile"),
            subtitle: L10n.tr("settings.general.copyAsFileNote"),
            trailing: copyAsFileSwitch
        ))

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.behavior"),
            symbol: "sparkles",
            card: card
        )
    }

    private func buildMCPSection() -> NSStackView {
        let card = SettingsCardView()
        addMCPEnableRow(to: card)
        addMCPPortRow(to: card)
        addMCPTokenRow(to: card)
        addMCPPermissionRow(to: card)
        updateMCPStatus(text: L10n.tr("settings.mcp.statusOff"), screenRecordingGranted: false)
        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.mcp.section"),
            symbol: "network",
            card: card
        )
    }

    @objc
    private func mcpToggleChanged() {
        mcpStatusPill.dotColor = mcpServerEnabled ? lastMCPStatusColor : .tertiaryLabelColor
    }

    @objc
    private func mcpPortEdited() {
        if isMCPPortValid {
            mcpPortErrorLabel.isHidden = true
        } else {
            showMCPPortValidationError()
        }
    }

    @objc
    private func mcpRetryClicked() {
        onMCPRetry?()
    }

    @objc
    private func copyMCPClicked() {
        onCopyMCPConfig?()
    }

    @objc
    private func rotateMCPClicked() {
        onRotateMCPToken?()
    }

    @objc
    private func mcpPermissionClicked() {
        onMCPPermissionCheck?()
    }

    @objc
    private func launchAtLoginToggled(_ sender: NSSwitch) {
        let desired = sender.state == .on
        do {
            let next = try launchAtLoginService.setEnabled(desired)
            applyLaunchAtLoginState(next)
            onStatusMessage?(next == .requiresApproval ? L10n.tr("settings.general.loginApproval") : "")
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

private extension SettingsGeneralTabView {
    func addMCPEnableRow(to card: SettingsCardView) {
        mcpSwitch.target = self
        mcpSwitch.action = #selector(mcpToggleChanged)
        UIComponentFactory.styleRoundedButton(mcpRetryButton, controlSize: .small)
        mcpRetryButton.target = self
        mcpRetryButton.action = #selector(mcpRetryClicked)
        mcpRetryButton.isHidden = true

        let enableHeader = SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.mcp.enable"),
            subtitle: L10n.tr("settings.mcp.privacyNote"),
            trailing: mcpSwitch
        )
        let statusRow = UIComponentFactory.row([mcpStatusPill, mcpRetryButton], spacing: 8)
        let content = NSStackView(views: [enableHeader, statusRow])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        enableHeader.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        card.addRow(content)
    }

    func addMCPPortRow(to card: SettingsCardView) {
        mcpPortField.target = self
        mcpPortField.action = #selector(mcpPortEdited)
        mcpPortField.alignment = .center
        mcpPortField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        mcpPortField.translatesAutoresizingMaskIntoConstraints = false
        mcpPortField.widthAnchor.constraint(equalToConstant: 88).isActive = true
        mcpPortErrorLabel.isHidden = true

        let portRow = SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.mcp.portLabel"),
            trailing: mcpPortField
        )
        let content = NSStackView(views: [portRow, mcpPortErrorLabel])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        portRow.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        card.addRow(content)
    }

    func addMCPTokenRow(to card: SettingsCardView) {
        for button in [mcpCopyButton, mcpRotateButton] {
            UIComponentFactory.styleRoundedButton(button, controlSize: .small)
        }
        mcpCopyButton.target = self
        mcpCopyButton.action = #selector(copyMCPClicked)
        mcpRotateButton.target = self
        mcpRotateButton.action = #selector(rotateMCPClicked)
        let tokenActions = UIComponentFactory.row([mcpCopyButton, mcpRotateButton], spacing: 8)
        let tokenNote = UIComponentFactory.noteLabel(L10n.tr("settings.mcp.tokenNote"))
        let content = NSStackView(views: [tokenActions, tokenNote])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6
        tokenNote.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        card.addRow(content)
    }

    func addMCPPermissionRow(to card: SettingsCardView) {
        UIComponentFactory.styleRoundedButton(mcpPermissionButton, controlSize: .small)
        mcpPermissionButton.target = self
        mcpPermissionButton.action = #selector(mcpPermissionClicked)
        let permRow = NSView()
        permRow.translatesAutoresizingMaskIntoConstraints = false
        mcpPermissionPill.translatesAutoresizingMaskIntoConstraints = false
        mcpPermissionButton.translatesAutoresizingMaskIntoConstraints = false
        permRow.addSubview(mcpPermissionPill)
        permRow.addSubview(mcpPermissionButton)
        NSLayoutConstraint.activate([
            mcpPermissionPill.leadingAnchor.constraint(equalTo: permRow.leadingAnchor),
            mcpPermissionPill.centerYAnchor.constraint(equalTo: permRow.centerYAnchor),
            mcpPermissionPill.trailingAnchor.constraint(
                lessThanOrEqualTo: mcpPermissionButton.leadingAnchor,
                constant: -10
            ),
            mcpPermissionButton.trailingAnchor.constraint(equalTo: permRow.trailingAnchor),
            mcpPermissionButton.centerYAnchor.constraint(equalTo: permRow.centerYAnchor),
            mcpPermissionButton.topAnchor.constraint(greaterThanOrEqualTo: permRow.topAnchor),
            mcpPermissionButton.bottomAnchor.constraint(lessThanOrEqualTo: permRow.bottomAnchor)
        ])
        card.addRow(permRow)
    }
}
