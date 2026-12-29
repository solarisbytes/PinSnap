import AppKit

extension AppDelegate {
    /// Production startup wiring only (called after !isRunningUnitTests guard in AppDelegate).
    /// Reads persisted opt-in preference and restores listening when enabled; never prompts for permission.
    func setupMCPServer() {
        let monitor = MCPSessionStateMonitor()
        monitor.startObserving()
        monitor.onBecameInactive = { [weak self] in
            guard let self, let controller = mcpServerController else { return }
            Task { await controller.handleSessionBecameInactive() }
        }
        mcpSessionMonitor = monitor

        let prefs = mcpPreferencesStore.load()
        let toolService = MCPToolService(
            screenCapturer: ScreenCaptureService(),
            ocrRecognizer: OCRService(),
            permissionProvider: permissionService,
            snapshotProvider: SystemScreenSnapshotProvider(),
            sessionStateProvider: monitor,
            extraExclusionProvider: { [weak self] in
                guard let self else { return [] }
                var extra = (captureManager.extraExcludedWindowNumbersProvider?() ?? [])
                if let toast = statusBarController?.toastWindowNumber { extra.append(toast) }
                if let delay = delayedCaptureController.overlayWindowNumber { extra.append(delay) }
                return extra
            }
        )
        let controller = MCPServerController(
            tokenStore: KeychainTokenStore(),
            configuredPort: prefs.port,
            sessionRegistry: MCPSessionRegistry(policy: .noIdleExpiry),
            toolExecutor: toolService,
            makeListener: { port in NWMCPSocketListener(port: port) },
            onStateChange: { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshMCPSettingsStatus() }
            }
        )
        mcpServerController = controller
        if prefs.enabled {
            Task { await controller.applyConfiguration(enabled: true, port: prefs.port) }
        }
    }

    func applyMCPServerPreferences(_ prefs: MCPPreferences) {
        guard mcpServerController != nil else { return }
        let previousTask = mcpPreferenceTask
        mcpPreferenceTask = Task { @MainActor [weak self] in
            _ = await previousTask?.value
            guard let self, let controller = mcpServerController else { return }
            await controller.applyConfiguration(enabled: prefs.enabled, port: prefs.port)
            refreshMCPSettingsStatus()
        }
    }

    func wireMCPSettingsCallbacks(on settingsController: ShortcutSettingsWindowController?) {
        guard !Self.isRunningUnitTests else { return }
        settingsController?.onCopyMCPConfig = { [weak self] in self?.copyMCPClientConfigFromUserClick() }
        settingsController?.onRotateMCPToken = { [weak self] in self?.confirmRotateMCPTokenFromUserClick() }
        settingsController?.onMCPPermissionCheck = { [weak self] in
            guard let self else { return }
            checkPermission()
            refreshMCPSettingsStatus()
        }
        settingsController?.onMCPRetry = { [weak self] in
            guard let self, let controller = mcpServerController else { return }
            var prefs = mcpPreferencesStore.load()
            prefs.enabled = true
            mcpPreferencesStore.save(prefs)
            shortcutSettingsController?.setMCPServerEnabledInUI(true)
            Task {
                await controller.applyConfiguration(enabled: true, port: prefs.port)
                await MainActor.run { [weak self] in self?.refreshMCPSettingsStatus() }
            }
        }
    }

    func refreshMCPSettingsStatus() {
        guard !Self.isRunningUnitTests, let controller = mcpServerController else { return }
        let granted = permissionService.isGranted
        runMCPStatusRefresh(
            fetch: { await controller.statusSnapshot() },
            apply: { [weak self] snapshot in
                let (text, isError) = Self.mcpStatusText(
                    state: snapshot.state,
                    configuredPort: snapshot.configuredPort
                )
                self?.shortcutSettingsController?.updateMCPStatus(
                    text: text,
                    screenRecordingGranted: granted,
                    isError: isError
                )
            }
        )
    }

    @discardableResult
    func runMCPStatusRefresh(
        fetch: @escaping @MainActor () async -> MCPControllerStatusSnapshot,
        apply: @escaping @MainActor (MCPControllerStatusSnapshot) -> Void
    ) -> Task<Void, Never> {
        mcpStatusRefreshGeneration &+= 1
        let generation = mcpStatusRefreshGeneration
        return Task { @MainActor [weak self] in
            let snapshot = await fetch()
            guard let self, generation == mcpStatusRefreshGeneration else { return }
            apply(snapshot)
        }
    }

    static func mcpStatusText(state: MCPServerState, configuredPort: Int) -> (String, Bool) {
        switch state {
        case .stopped:
            (L10n.tr("settings.mcp.statusOff"), false)
        case .starting:
            (L10n.tr("settings.mcp.statusStarting"), false)
        case let .running(port):
            (L10n.format("settings.mcp.statusListening", "\(Int(port))"), false)
        case let .failed(error):
            switch error {
            case let .keychainUnavailable(status):
                (L10n.format("settings.mcp.errorKeychain", "\(Int(status))"), true)
            case .tokenGenerationFailed:
                (L10n.tr("settings.mcp.errorTokenGeneration"), true)
            case .portInUse:
                (L10n.format("settings.mcp.errorPortInUse", "\(configuredPort)"), true)
            case .bindFailed:
                (L10n.tr("settings.mcp.errorBindFailed"), true)
            }
        }
    }

    /// Sole clipboard write in the MCP feature, reachable only from the explicit Copy Config button.
    private func copyMCPClientConfigFromUserClick() {
        guard let controller = mcpServerController else { return }
        let action = MCPCopyConfigAction(
            makeSnippet: { try await controller.makeClientConfigSnippet() },
            writeClipboard: { snippet in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(snippet, forType: .string)
            }
        )
        Task { @MainActor [weak self] in
            let ok = await action.perform()
            let snapshot = await controller.statusSnapshot()
            let message = Self.mcpConfigCopyConfirmation(
                copySucceeded: ok,
                serverRunning: snapshot.state.isRunningMCP
            )
            self?.shortcutSettingsController?.showMCPStatusMessage(message)
        }
    }

    nonisolated static func mcpConfigCopyConfirmation(
        copySucceeded: Bool,
        serverRunning: Bool
    ) -> String {
        guard copySucceeded else { return L10n.tr("settings.mcp.configCopyFailed") }
        return serverRunning
            ? L10n.tr("settings.mcp.configCopied")
            : L10n.tr("settings.mcp.configCopiedServerOff")
    }

    private func confirmRotateMCPTokenFromUserClick() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("settings.mcp.rotateConfirmTitle")
        alert.informativeText = L10n.tr("settings.mcp.rotateConfirmMessage")
        alert.addButton(withTitle: L10n.tr("settings.mcp.rotateToken"))
        alert.addButton(withTitle: L10n.tr("alert.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, let controller = mcpServerController else { return }
        Task { [weak self] in
            let ok = await controller.rotateToken()
            await MainActor.run {
                let message = ok ? L10n.tr("settings.mcp.rotateSucceeded") : L10n.tr("settings.mcp.rotateFailed")
                self?.shortcutSettingsController?.showMCPStatusMessage(message)
            }
        }
    }
}

private extension MCPServerState {
    var isRunningMCP: Bool {
        if case .running = self { return true }
        return false
    }
}
