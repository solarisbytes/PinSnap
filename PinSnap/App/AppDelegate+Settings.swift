import AppKit

extension AppDelegate {
    func openShortcutSettings(initialTab: SettingsTab = .general) {
        let snapshot = currentSettingsSnapshot()
        if let shortcutSettingsController {
            shortcutSettingsController.reload(snapshot: snapshot)
            shortcutSettingsController.showWindowAndActivate(tab: initialTab)
            wireMCPSettingsCallbacks(on: shortcutSettingsController)
            refreshMCPSettingsStatus()
            return
        }
        let controller = ShortcutSettingsWindowController(
            snapshot: snapshot,
            launchAtLoginService: launchAtLoginService,
            savePreferencesStore: savePreferencesStore,
            initialTab: initialTab,
            onApply: { [weak self] updated in
                self?.applySettings(updated) ?? false
            }
        )
        controller.onRecordingStateChanged = { [weak self] isRecording in
            guard let self else { return }
            if isRecording {
                hotKeyManager.suspend()
            } else {
                let failures = hotKeyManager.update(shortcuts: shortcutStore.allShortcuts, rollbackOnFailure: true)
                if !failures.isEmpty {
                    logger
                        .error("Failed to restore global hotkeys: \(failures.joined(separator: ","), privacy: .public)")
                }
            }
        }
        controller.onClose = { [weak self] in self?.shortcutSettingsController = nil }
        wireMCPSettingsCallbacks(on: controller)
        refreshMCPSettingsStatus()
        shortcutSettingsController = controller
        controller.showWindowAndActivate(tab: initialTab)
    }

    private func currentSettingsSnapshot() -> AppSettingsSnapshot {
        AppSettingsSnapshot(
            shortcuts: shortcutStore.allShortcuts,
            ignoredBundleIDs: shortcutStore.ignoredBundleIdentifiers,
            copyAsFileEnabled: captureManager.isCopyAsFileEnabled,
            magnifierEnabled: captureManager.isMagnifierEnabled,
            windowSnappingEnabled: captureManager.isWindowSnappingEnabled,
            autoCheckUpdatesEnabled: updateService.autoCheckEnabled,
            delayedCaptureSeconds: delayedCaptureSeconds,
            defaultPinShadowEnabled: pinManager.defaultPinShadowEnabled,
            defaultPinCornerRadius: pinManager.defaultPinCornerRadius,
            savePreferences: savePreferencesStore.load(),
            appLanguage: L10n.loadPreference(),
            whiteboardPreferences: whiteboardPreferencesStore.load(),
            hdrCaptureEnabled: capturePreferencesStore.load().hdrCaptureEnabled,
            mcpServerEnabled: mcpPreferencesStore.load().enabled,
            mcpServerPort: mcpPreferencesStore.load().port
        )
    }

    private func prepareDirectoryBookmark(_ change: SaveDirectoryChange) throws -> (data: Data, path: String)? {
        guard case let .set(directoryURL) = change else { return nil }
        let data = try savePreferencesStore.makeDefaultDirectoryBookmarkData(for: directoryURL)
        return (data, directoryURL.path)
    }

    private func commitDirectoryChange(_ change: SaveDirectoryChange, prepared: (data: Data, path: String)?) {
        if let prepared {
            savePreferencesStore.savePreparedDefaultDirectoryBookmark(
                data: prepared.data,
                displayPath: prepared.path
            )
        } else if case .clear = change {
            savePreferencesStore.clearDefaultDirectoryBookmark()
        }
    }

    private func applySettings(_ snapshot: AppSettingsSnapshot) -> Bool {
        let preparedBookmark: (data: Data, path: String)?
        do {
            preparedBookmark = try prepareDirectoryBookmark(snapshot.defaultDirectoryChange)
        } catch {
            showAlert(title: L10n.tr("settings.error.saveTitle"), message: L10n.tr("settings.error.invalidDirectory"))
            return false
        }
        let failures = hotKeyManager.update(shortcuts: snapshot.shortcuts, rollbackOnFailure: true)
        if !failures.isEmpty {
            let rollbackMessage = hotKeyManager.lastUpdateRolledBackCleanly
                ? L10n.tr("settings.error.hotkeyRollbackKept")
                : L10n.tr("settings.error.hotkeyRollbackFailed")
            showAlert(
                title: L10n.tr("settings.error.saveTitle"),
                message: L10n.format(
                    "settings.error.hotkeyConflict",
                    failures.joined(separator: L10n.tr("common.listSeparator")),
                    rollbackMessage
                )
            )
            return false
        }
        for action in HotKeyAction.allCases {
            shortcutStore.setShortcut(snapshot.shortcuts[action], for: action)
        }
        shortcutStore.ignoredBundleIdentifiers = snapshot.ignoredBundleIDs
        captureManager.isCopyAsFileEnabled = snapshot.copyAsFileEnabled
        captureManager.scrollCaptureCoordinator.updateCopyAsFileEnabled(snapshot.copyAsFileEnabled)
        captureManager.isMagnifierEnabled = snapshot.magnifierEnabled
        captureManager.isWindowSnappingEnabled = snapshot.windowSnappingEnabled
        updateService.setAutoCheckEnabled(snapshot.autoCheckUpdatesEnabled)
        delayedCaptureSeconds = min(max(snapshot.delayedCaptureSeconds, 1), 15)
        pinManager.setDefaultShadowEnabled(snapshot.defaultPinShadowEnabled, applyToExisting: false)
        pinManager.setDefaultCornerRadius(snapshot.defaultPinCornerRadius, applyToExisting: false)
        savePreferencesStore.save(snapshot.savePreferences)
        var capturePrefs = capturePreferencesStore.load()
        capturePrefs.hdrCaptureEnabled = snapshot.hdrCaptureEnabled
        capturePreferencesStore.save(capturePrefs)
        whiteboardPreferencesStore.save(snapshot.whiteboardPreferences)
        applyMCPPreferencesFromSnapshot(snapshot)
        L10n.savePreference(snapshot.appLanguage)
        commitDirectoryChange(snapshot.defaultDirectoryChange, prepared: preparedBookmark)
        persistAppPreferences()
        if !snapshot.copyAsFileEnabled {
            cancelPendingCodeCardFileCopy()
            captureManager.cancelPendingFileCopies()
            pasteboardService.tempFileStore.cleanupAll()
        }
        statusBarController?.refreshMenu()
        return true
    }

    private func applyMCPPreferencesFromSnapshot(_ snapshot: AppSettingsSnapshot) {
        let mcpPrefs = MCPPreferences(
            enabled: snapshot.mcpServerEnabled,
            port: snapshot.mcpServerPort
        ).normalized()
        mcpPreferencesStore.save(mcpPrefs)
        if !Self.isRunningUnitTests {
            applyMCPServerPreferences(mcpPrefs)
        }
    }
}
