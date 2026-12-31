import Cocoa

@MainActor
final class SettingsMCPView: NSView, NSTextFieldDelegate {
    let mcpSwitch = SettingsFormSupport.makeSwitch()
    let statusDot = SettingsStatusDotView()
    let statusLabel = NSTextField(labelWithString: "")
    let retryButton = NSButton(title: L10n.tr("settings.mcp.retry"), target: nil, action: nil)
    let portField = NSTextField(string: "\(MCPPreferences.defaultPort)")
    let portErrorLabel = NSTextField(labelWithString: "")
    let permissionIconView = NSImageView()
    let permissionLabel = NSTextField(labelWithString: "")
    let permissionButton = NSButton(title: L10n.tr("settings.mcp.checkPermission"), target: nil, action: nil)
    let copyButton = NSButton(title: L10n.tr("settings.mcp.copyConfig"), target: nil, action: nil)
    let rotateButton = NSButton(
        title: L10n.tr("settings.mcp.rotateToken") + "…",
        target: nil,
        action: nil
    )
    let actionNoteLabel = NSTextField(wrappingLabelWithString: "")

    var dependentRows: [SettingsCardRow] = []
    var actionNoteRow: SettingsCardRow?
    var noteHideWorkItem: DispatchWorkItem?
    var lastValidPort = MCPPreferences.defaultPort
    var appliedPreferences = MCPPreferences()
    var isApplyingState = false

    var onPreferencesChanged: ((MCPPreferences) -> Void)?
    var onCopyMCPConfig: (() -> Void)?
    var onRotateMCPToken: (() -> Void)?
    var onMCPPermissionCheck: (() -> Void)?
    var onMCPRetry: (() -> Void)?

    var mcpServerEnabled: Bool {
        get { mcpSwitch.state == .on }
        set {
            mcpSwitch.state = newValue ? .on : .off
            appliedPreferences.enabled = newValue
            syncDependentVisibility()
            if newValue {
                if statusLabel.stringValue == L10n.tr("settings.mcp.statusOff") {
                    statusLabel.stringValue = L10n.tr("settings.mcp.statusStarting")
                    statusDot.dotColor = .systemOrange
                }
            } else {
                noteHideWorkItem?.cancel()
                statusLabel.stringValue = L10n.tr("settings.mcp.statusOff")
                statusDot.dotColor = .tertiaryLabelColor
                retryButton.isHidden = true
            }
        }
    }

    var mcpServerPort: Int {
        get {
            let text = portField.stringValue.trimmingCharacters(in: .whitespaces)
            return Self.validPort(from: text) ?? lastValidPort
        }
        set {
            portField.stringValue = "\(newValue)"
            if let valid = Self.validPort(from: "\(newValue)") {
                lastValidPort = valid
                appliedPreferences.port = valid
            }
            clearPortError()
        }
    }

    var isMCPPortValid: Bool {
        let text = portField.stringValue.trimmingCharacters(in: .whitespaces)
        return Self.validPort(from: text) != nil
    }

    /// Exposed for tests and accessibility inspection.
    var mcpStatusText: String {
        statusLabel.stringValue
    }

    var mcpStatusDotColor: NSColor {
        statusDot.dotColor
    }

    var mcpSwitchControl: NSSwitch {
        mcpSwitch
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func showMCPPortValidationError() {
        portErrorLabel.stringValue = L10n.tr("settings.mcp.invalidPort")
        portErrorLabel.isHidden = false
        portField.textColor = .systemRed
    }

    func updateMCPStatus(
        text: String,
        screenRecordingGranted: Bool,
        isError: Bool = false,
        isListening: Bool? = nil
    ) {
        statusLabel.stringValue = text
        if isError {
            statusDot.dotColor = .systemRed
        } else if !mcpServerEnabled {
            statusDot.dotColor = .tertiaryLabelColor
        } else {
            let listening = isListening ?? text.contains("127.0.0.1")
            if listening {
                statusDot.dotColor = .systemGreen
            } else if text == L10n.tr("settings.mcp.statusStarting") {
                statusDot.dotColor = .systemOrange
            } else {
                statusDot.dotColor = .tertiaryLabelColor
            }
        }
        retryButton.isHidden = !isError
        applyPermissionState(granted: screenRecordingGranted)
    }

    func showMCPStatusMessage(_ message: String) {
        guard mcpServerEnabled else { return }
        noteHideWorkItem?.cancel()
        actionNoteLabel.stringValue = message
        actionNoteRow?.isHidden = false
        let workItem = DispatchWorkItem { [weak self] in
            self?.actionNoteRow?.isHidden = true
        }
        noteHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: workItem)
    }

    static func validPort(from text: String) -> Int? {
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }), let port = Int(text) else {
            return nil
        }
        return MCPPreferences.validPortRange.contains(port) ? port : nil
    }

    private func buildUI() {
        let form = SettingsFormSupport.makeScrollableForm()
        SettingsFormSupport.installScrollableForm(form, in: self)
        let stack = form.stack

        let card = SettingsCardView()

        mcpSwitch.target = self
        mcpSwitch.action = #selector(mcpToggleChanged)
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.mcp.enable"),
            subtitle: L10n.tr("settings.mcp.privacyNote"),
            trailing: mcpSwitch
        ))

        let statusRow = buildStatusRow(on: card)
        let portRow = buildPortRow(on: card)
        let permissionRow = buildPermissionRow(on: card)
        let actionsRow = buildActionsRow(on: card)
        dependentRows = [statusRow, portRow, permissionRow, actionsRow]

        buildActionNoteRow(on: card)
        buildPrivacyFootnote(on: card)
        syncDependentVisibility()
        updateMCPStatus(text: L10n.tr("settings.mcp.statusOff"), screenRecordingGranted: false)

        let section = SettingsFormSupport.makeSection(title: L10n.tr("settings.mcp.section"), card: card)
        SettingsFormSupport.addFullWidth(section, to: stack)
    }

    private func buildStatusRow(on card: SettingsCardView) -> SettingsCardRow {
        statusDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        statusDot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        UIComponentFactory.styleRoundedButton(retryButton, controlSize: .small)
        retryButton.target = self
        retryButton.action = #selector(retryClicked)
        retryButton.isHidden = true
        let trailing = UIComponentFactory.row([statusDot, statusLabel, retryButton], spacing: 6)
        return card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.mcp.statusTitle"),
            trailing: trailing
        ))
    }

    private func buildPortRow(on card: SettingsCardView) -> SettingsCardRow {
        portField.alignment = .center
        portField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        portField.translatesAutoresizingMaskIntoConstraints = false
        portField.widthAnchor.constraint(equalToConstant: 72).isActive = true
        portField.delegate = self
        portField.target = self
        portField.action = #selector(portCommitted)
        portField.setAccessibilityIdentifier("settings.mcpPort")
        portField.setAccessibilityLabel(L10n.tr("settings.mcp.portLabel"))

        portErrorLabel.font = .systemFont(ofSize: 11.5)
        portErrorLabel.textColor = .systemRed
        portErrorLabel.alignment = .right
        portErrorLabel.isHidden = true
        portErrorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let trailing = NSStackView(views: [portField, portErrorLabel])
        trailing.orientation = .vertical
        trailing.alignment = .trailing
        trailing.spacing = 4
        return card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.mcp.portLabel"),
            subtitle: L10n.tr("settings.mcp.portSubtitle"),
            trailing: trailing
        ))
    }

    private func buildPermissionRow(on card: SettingsCardView) -> SettingsCardRow {
        permissionIconView.translatesAutoresizingMaskIntoConstraints = false
        permissionIconView.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        NSLayoutConstraint.activate([
            permissionIconView.widthAnchor.constraint(equalToConstant: 15),
            permissionIconView.heightAnchor.constraint(equalToConstant: 15)
        ])
        permissionLabel.font = .systemFont(ofSize: 12)
        permissionLabel.textColor = .secondaryLabelColor
        UIComponentFactory.styleRoundedButton(permissionButton, controlSize: .small)
        permissionButton.target = self
        permissionButton.action = #selector(permissionClicked)
        let trailing = UIComponentFactory.row([permissionIconView, permissionLabel, permissionButton], spacing: 6)
        return card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.mcp.permissionTitle"),
            subtitle: L10n.tr("settings.mcp.permissionSubtitle"),
            trailing: trailing
        ))
    }

    private func buildActionsRow(on card: SettingsCardView) -> SettingsCardRow {
        for button in [copyButton, rotateButton] {
            UIComponentFactory.styleRoundedButton(button, controlSize: .small)
        }
        copyButton.target = self
        copyButton.action = #selector(copyClicked)
        rotateButton.target = self
        rotateButton.action = #selector(rotateClicked)
        let trailing = UIComponentFactory.row([copyButton, rotateButton], spacing: 8)
        return card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.mcp.clientConfigTitle"),
            subtitle: L10n.tr("settings.mcp.tokenNote"),
            trailing: trailing
        ))
    }

    private func buildActionNoteRow(on card: SettingsCardView) {
        actionNoteLabel.font = .systemFont(ofSize: 11.5)
        actionNoteLabel.textColor = .secondaryLabelColor
        actionNoteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = card.addRow(actionNoteLabel, insetVertical: 9)
        row.isHidden = true
        actionNoteRow = row
    }

    private func buildPrivacyFootnote(on card: SettingsCardView) {
        let summary = NSTextField(wrappingLabelWithString: L10n.tr("settings.mcp.privacySummary"))
        summary.font = .systemFont(ofSize: 11.5)
        summary.textColor = .secondaryLabelColor
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summary.translatesAutoresizingMaskIntoConstraints = false

        let button = SettingsFormSupport.makeLinkButton(
            title: L10n.tr("settings.mcp.privacyButton"),
            target: self,
            action: #selector(privacyClicked)
        )
        button.translatesAutoresizingMaskIntoConstraints = false

        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(summary)
        row.addSubview(button)
        NSLayoutConstraint.activate([
            summary.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            summary.topAnchor.constraint(equalTo: row.topAnchor),
            summary.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            summary.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -12),
            button.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            button.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        card.addRow(row, insetVertical: 10)
    }
}
