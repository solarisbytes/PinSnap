import AppKit

extension StatusBarController {
    static func mcpParentTitle(
        enabled: Bool,
        state: MCPServerState
    ) -> String {
        if !enabled {
            switch state {
            case .stopped, .failed:
                return L10n.tr("menu.mcp.off")
            case .starting, .running:
                return L10n.tr("menu.mcp.stopping")
            }
        }
        switch state {
        case .stopped, .starting:
            return L10n.tr("menu.mcp.starting")
        case let .running(port):
            return L10n.format("menu.mcp.running", "\(Int(port))")
        case .failed:
            return L10n.tr("menu.mcp.error")
        }
    }

    func makeMCPMenuItem() -> NSMenuItem {
        let submenu = UIComponentFactory.autoMenu()
        mcpToggleItem.action = #selector(toggleMCPServerClicked)
        mcpToggleItem.target = self
        submenu.addItem(mcpToggleItem)

        mcpErrorDetailItem.isEnabled = false
        mcpErrorDetailItem.isHidden = true
        submenu.addItem(mcpErrorDetailItem)

        mcpRetryItem.action = #selector(retryMCPServerClicked)
        mcpRetryItem.target = self
        mcpRetryItem.isHidden = true
        submenu.addItem(mcpRetryItem)

        mcpCopyConfigItem.action = #selector(copyMCPConfigClicked)
        mcpCopyConfigItem.target = self
        submenu.addItem(mcpCopyConfigItem)

        submenu.addItem(.separator())

        mcpOpenSettingsItem.action = #selector(openMCPSettingsClicked)
        mcpOpenSettingsItem.target = self
        submenu.addItem(mcpOpenSettingsItem)

        mcpMenuItem.submenu = submenu
        return mcpMenuItem
    }

    func refreshMCPMenuItems(state: StatusMenuState) {
        mcpMenuItem.title = Self.mcpParentTitle(
            enabled: state.mcpServerEnabled,
            state: state.mcpServerState
        )
        mcpToggleItem.title = L10n.tr("menu.mcp.enable")
        mcpToggleItem.state = state.mcpServerEnabled ? .on : .off
        mcpToggleItem.isEnabled = true

        mcpRetryItem.title = L10n.tr("menu.mcp.retry")
        mcpCopyConfigItem.title = L10n.tr("menu.mcp.copyConfig")
        mcpOpenSettingsItem.title = L10n.tr("menu.mcp.settings")
        mcpOpenSettingsItem.isEnabled = true

        if state.mcpServerEnabled, case .failed = state.mcpServerState {
            let (errorText, _) = AppDelegate.mcpStatusText(
                state: state.mcpServerState,
                configuredPort: state.mcpConfiguredPort
            )
            mcpErrorDetailItem.title = errorText
            mcpErrorDetailItem.isHidden = false
            mcpErrorDetailItem.isEnabled = false
            mcpRetryItem.isHidden = false
            mcpRetryItem.isEnabled = true
        } else {
            mcpErrorDetailItem.title = ""
            mcpErrorDetailItem.isHidden = true
            mcpErrorDetailItem.isEnabled = false
            mcpRetryItem.isHidden = true
            mcpRetryItem.isEnabled = false
        }

        let canCopyConfig = if !state.mcpServerEnabled {
            false
        } else {
            switch state.mcpServerState {
            case .running, .failed:
                true
            case .stopped, .starting:
                false
            }
        }
        mcpCopyConfigItem.isEnabled = canCopyConfig
    }

    @objc
    private func toggleMCPServerClicked() { onToggleMCPServer?() }

    @objc
    private func retryMCPServerClicked() { onRetryMCPServer?() }

    @objc
    private func copyMCPConfigClicked() { onCopyMCPConfig?() }

    @objc
    private func openMCPSettingsClicked() { onOpenMCPSettings?() }
}
