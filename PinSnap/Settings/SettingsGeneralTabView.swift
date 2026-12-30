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
    private let mcpCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.mcp.enable"),
        target: nil,
        action: nil
    )
    private let mcpPortField = NSTextField(string: "\(MCPPreferences.defaultPort)")
    private let mcpPortErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let mcpStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let mcpRetryButton = NSButton(
        title: L10n.tr("settings.mcp.retry"),
        target: nil,
        action: nil
    )
    private let mcpPermissionLabel = NSTextField(labelWithString: "")
    private let mcpCopyButton = NSButton(
        title: L10n.tr("settings.mcp.copyConfig"),
        target: nil,
        action: nil
    )
    private let mcpRotateButton = NSButton(
        title: L10n.tr("settings.mcp.rotateToken"),
        target: nil,
        action: nil
    )
    private let mcpPermissionButton = NSButton(
        title: L10n.tr("settings.mcp.checkPermission"),
        target: nil,
        action: nil
    )

    var onCopyMCPConfig: (() -> Void)?
    var onRotateMCPToken: (() -> Void)?
    var onMCPPermissionCheck: (() -> Void)?
    var onMCPRetry: (() -> Void)?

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

    var mcpServerEnabled: Bool {
        get { mcpCheckbox.state == .on }
        set { mcpCheckbox.state = newValue ? .on : .off }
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

    func updateMCPStatus(text: String, screenRecordingGranted: Bool, isError: Bool = false) {
        mcpStatusLabel.stringValue = text
        mcpRetryButton.isHidden = !isError
        mcpPermissionLabel.stringValue = screenRecordingGranted
            ? L10n.tr("settings.mcp.permissionGranted")
            : L10n.tr("settings.mcp.permissionMissing")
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
        let stack = SettingsFormSupport.makeFormStack(in: self, scrollable: true)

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

        buildMCPSection(in: stack)
    }

    private func buildMCPSection(in stack: NSStackView) {
        SettingsFormSupport.addFullWidth(UIComponentFactory.horizontalBoxSeparator(), to: stack)

        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false

        content.addArrangedSubview(mcpCheckbox)

        let privacyLabel = UIComponentFactory.noteLabel(L10n.tr("settings.mcp.privacyNote"))
        SettingsFormSupport.addFullWidth(privacyLabel, to: content)

        mcpPortField.target = self
        mcpPortField.action = #selector(mcpPortEdited)
        mcpPortField.translatesAutoresizingMaskIntoConstraints = false
        mcpPortField.widthAnchor.constraint(equalToConstant: 96).isActive = true
        content.addArrangedSubview(SettingsFormSupport.fieldRow(
            L10n.tr("settings.mcp.portLabel"),
            view: mcpPortField
        ))
        mcpPortErrorLabel.font = .systemFont(ofSize: 11)
        mcpPortErrorLabel.textColor = .systemOrange
        mcpPortErrorLabel.isHidden = true
        SettingsFormSupport.addFullWidth(mcpPortErrorLabel, to: content)
        buildMCPStatusAndButtons(in: content)

        let container = NSView()
        container.autoresizingMask = [.width, .height]
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12)
        ])

        let box = NSBox()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.title = L10n.tr("settings.mcp.section")
        box.titlePosition = .atTop
        box.boxType = .primary
        box.contentView = container
        SettingsFormSupport.addFullWidth(box, to: stack)
    }

    private func buildMCPStatusAndButtons(in stack: NSStackView) {
        mcpStatusLabel.font = .systemFont(ofSize: 11)
        mcpStatusLabel.textColor = .secondaryLabelColor
        mcpRetryButton.bezelStyle = .rounded
        mcpRetryButton.controlSize = .small
        mcpRetryButton.target = self
        mcpRetryButton.action = #selector(mcpRetryClicked)
        mcpRetryButton.isHidden = true
        let statusRow = NSStackView(views: [mcpStatusLabel, mcpRetryButton])
        statusRow.orientation = .horizontal
        statusRow.spacing = 8
        stack.addArrangedSubview(statusRow)

        for button in [mcpCopyButton, mcpRotateButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
        }
        mcpCopyButton.target = self
        mcpCopyButton.action = #selector(copyMCPClicked)
        mcpRotateButton.target = self
        mcpRotateButton.action = #selector(rotateMCPClicked)
        let buttonRow = NSStackView(views: [mcpCopyButton, mcpRotateButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8
        stack.addArrangedSubview(buttonRow)
        let tokenNote = UIComponentFactory.noteLabel(L10n.tr("settings.mcp.tokenNote"))
        SettingsFormSupport.addFullWidth(tokenNote, to: stack)

        mcpPermissionLabel.font = .systemFont(ofSize: 11)
        mcpPermissionButton.bezelStyle = .rounded
        mcpPermissionButton.controlSize = .small
        mcpPermissionButton.target = self
        mcpPermissionButton.action = #selector(mcpPermissionClicked)
        let permissionRow = NSStackView(views: [mcpPermissionLabel, mcpPermissionButton])
        permissionRow.orientation = .horizontal
        permissionRow.spacing = 8
        stack.addArrangedSubview(permissionRow)
        updateMCPStatus(text: L10n.tr("settings.mcp.statusOff"), screenRecordingGranted: false)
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
