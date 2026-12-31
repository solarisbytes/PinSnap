import Cocoa

@MainActor
extension SettingsMCPView {
    func syncDependentVisibility() {
        let enabled = mcpSwitch.state == .on
        for row in dependentRows {
            row.isHidden = !enabled
        }
        if !enabled {
            actionNoteRow?.isHidden = true
        }
    }

    func applyPermissionState(granted: Bool) {
        if granted {
            permissionIconView.image = NSImage(
                systemSymbolName: "checkmark.circle.fill",
                accessibilityDescription: L10n.tr("settings.mcp.permissionGranted")
            )
            permissionIconView.contentTintColor = .systemGreen
            permissionLabel.stringValue = L10n.tr("settings.mcp.permissionGranted")
            permissionButton.isHidden = true
        } else {
            permissionIconView.image = NSImage(
                systemSymbolName: "exclamationmark.circle.fill",
                accessibilityDescription: L10n.tr("settings.mcp.permissionMissing")
            )
            permissionIconView.contentTintColor = .systemOrange
            permissionLabel.stringValue = L10n.tr("settings.mcp.permissionMissing")
            permissionButton.isHidden = false
        }
    }

    func clearPortError() {
        portErrorLabel.stringValue = ""
        portErrorLabel.isHidden = true
        portField.textColor = .labelColor
    }

    func validatePort(showError: Bool) -> Bool {
        let text = portField.stringValue.trimmingCharacters(in: .whitespaces)
        let valid = Self.validPort(from: text) != nil
        if valid {
            clearPortError()
        } else if showError {
            showMCPPortValidationError()
        }
        return valid
    }

    func commitPortIfValid() {
        guard !isApplyingState, validatePort(showError: true),
              let port = Self.validPort(from: portField.stringValue.trimmingCharacters(in: .whitespaces))
        else { return }
        let prefs = MCPPreferences(enabled: mcpServerEnabled, port: port)
        lastValidPort = port
        guard prefs != appliedPreferences else { return }
        appliedPreferences = prefs
        onPreferencesChanged?(prefs)
    }

    func commitPendingEdits() {
        guard mcpServerEnabled else { return }
        commitPortIfValid()
    }

    @objc
    func mcpToggleChanged() {
        guard !isApplyingState else { return }
        let enabled = mcpServerEnabled
        if enabled {
            guard validatePort(showError: true) else {
                statusLabel.stringValue = L10n.tr("settings.mcp.statusInvalidPort")
                statusDot.dotColor = .systemOrange
                retryButton.isHidden = true
                syncDependentVisibility()
                return
            }
            statusLabel.stringValue = L10n.tr("settings.mcp.statusStarting")
            statusDot.dotColor = .systemOrange
            retryButton.isHidden = true
        } else {
            noteHideWorkItem?.cancel()
            statusLabel.stringValue = L10n.tr("settings.mcp.statusOff")
            statusDot.dotColor = .tertiaryLabelColor
            retryButton.isHidden = true
        }
        syncDependentVisibility()
        let port = Self.validPort(from: portField.stringValue.trimmingCharacters(in: .whitespaces)) ?? lastValidPort
        let prefs = MCPPreferences(enabled: enabled, port: port)
        guard prefs != appliedPreferences else { return }
        appliedPreferences = prefs
        onPreferencesChanged?(prefs)
    }

    @objc
    func portCommitted() {
        commitPortIfValid()
    }

    func controlTextDidChange(_: Notification) {
        guard !isApplyingState else { return }
        _ = validatePort(showError: true)
    }

    func controlTextDidEndEditing(_: Notification) {
        commitPortIfValid()
    }

    @objc
    func retryClicked() {
        guard let onMCPRetry else { return }
        statusLabel.stringValue = L10n.tr("settings.mcp.statusStarting")
        statusDot.dotColor = .systemOrange
        retryButton.isHidden = true
        onMCPRetry()
    }

    @objc
    func copyClicked() {
        onCopyMCPConfig?()
    }

    @objc
    func rotateClicked() {
        onRotateMCPToken?()
    }

    @objc
    func permissionClicked() {
        onMCPPermissionCheck?()
    }

    @objc
    func privacyClicked() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("settings.mcp.privacyDetailsTitle")
        alert.informativeText = L10n.tr("settings.mcp.privacyDetails")
        alert.addButton(withTitle: L10n.tr("alert.ok"))
        if let window {
            alert.beginSheetModal(for: window) { _ in }
        } else {
            alert.runModal()
        }
    }
}
