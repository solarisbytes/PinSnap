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
        let mcpPrefs = mcpPreferencesStore.load()
        return AppSettingsSnapshot(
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
            mcpServerEnabled: mcpPrefs.enabled,
            mcpServerPort: mcpPrefs.port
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
        let current = currentSettingsSnapshot()
        let directoryChange = snapshot.defaultDirectoryChange
        let preparedBookmark: (data: Data, path: String)?
        do {
            preparedBookmark = try prepareDirectoryBookmark(directoryChange)
        } catch {
            showAlert(title: L10n.tr("settings.error.saveTitle"), message: L10n.tr("settings.error.invalidDirectory"))
            return false
        }
        guard applyHotKeyChanges(from: current, to: snapshot) else { return false }
        applyAppPreferenceChanges(from: current, to: snapshot)
        applyCapturePreferenceChanges(from: current, to: snapshot)
        applySavePreferenceChanges(from: current, to: snapshot)
        applyMCPAndLanguageChanges(from: current, to: snapshot)
        if directoryChange != .unchanged {
            commitDirectoryChange(directoryChange, prepared: preparedBookmark)
        }
        let appPreferencesChanged = snapshot.copyAsFileEnabled != current.copyAsFileEnabled
            || snapshot.magnifierEnabled != current.magnifierEnabled
            || snapshot.windowSnappingEnabled != current.windowSnappingEnabled
            || snapshot.delayedCaptureSeconds != current.delayedCaptureSeconds
            || snapshot.defaultPinShadowEnabled != current.defaultPinShadowEnabled
            || snapshot.defaultPinCornerRadius != current.defaultPinCornerRadius
        if appPreferencesChanged {
            persistAppPreferences()
        }
        let menuNeedsRefresh = appPreferencesChanged
            || snapshot.shortcuts != current.shortcuts
            || snapshot.autoCheckUpdatesEnabled != current.autoCheckUpdatesEnabled
            || snapshot.appLanguage != current.appLanguage
            || snapshot.mcpServerEnabled != current.mcpServerEnabled
            || snapshot.mcpServerPort != current.mcpServerPort
        if menuNeedsRefresh {
            statusBarController?.refreshMenu()
        }
        return true
    }

    private func applyHotKeyChanges(from current: AppSettingsSnapshot, to snapshot: AppSettingsSnapshot) -> Bool {
        guard snapshot.shortcuts != current.shortcuts else { return true }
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
        return true
    }

    private func applyAppPreferenceChanges(from current: AppSettingsSnapshot, to snapshot: AppSettingsSnapshot) {
        if snapshot.ignoredBundleIDs != current.ignoredBundleIDs {
            shortcutStore.ignoredBundleIdentifiers = snapshot.ignoredBundleIDs
        }
        if snapshot.copyAsFileEnabled != current.copyAsFileEnabled {
            captureManager.isCopyAsFileEnabled = snapshot.copyAsFileEnabled
            captureManager.scrollCaptureCoordinator.updateCopyAsFileEnabled(snapshot.copyAsFileEnabled)
            if !snapshot.copyAsFileEnabled {
                cancelPendingCodeCardFileCopy()
                captureManager.cancelPendingFileCopies()
                pasteboardService.tempFileStore.cleanupAll()
            }
        }
        if snapshot.magnifierEnabled != current.magnifierEnabled {
            captureManager.isMagnifierEnabled = snapshot.magnifierEnabled
        }
        if snapshot.windowSnappingEnabled != current.windowSnappingEnabled {
            captureManager.isWindowSnappingEnabled = snapshot.windowSnappingEnabled
        }
        if snapshot.autoCheckUpdatesEnabled != current.autoCheckUpdatesEnabled {
            updateService.setAutoCheckEnabled(snapshot.autoCheckUpdatesEnabled)
        }
    }

    private func applyCapturePreferenceChanges(from current: AppSettingsSnapshot, to snapshot: AppSettingsSnapshot) {
        if snapshot.delayedCaptureSeconds != current.delayedCaptureSeconds {
            delayedCaptureSeconds = min(max(snapshot.delayedCaptureSeconds, 1), 15)
        }
        if snapshot.defaultPinShadowEnabled != current.defaultPinShadowEnabled {
            pinManager.setDefaultShadowEnabled(snapshot.defaultPinShadowEnabled, applyToExisting: false)
        }
        if snapshot.defaultPinCornerRadius != current.defaultPinCornerRadius {
            pinManager.setDefaultCornerRadius(snapshot.defaultPinCornerRadius, applyToExisting: false)
        }
        if snapshot.hdrCaptureEnabled != current.hdrCaptureEnabled {
            var capturePrefs = capturePreferencesStore.load()
            capturePrefs.hdrCaptureEnabled = snapshot.hdrCaptureEnabled
            capturePreferencesStore.save(capturePrefs)
        }
        if snapshot.whiteboardPreferences != current.whiteboardPreferences {
            whiteboardPreferencesStore.save(snapshot.whiteboardPreferences)
        }
    }

    private func applySavePreferenceChanges(from current: AppSettingsSnapshot, to snapshot: AppSettingsSnapshot) {
        guard snapshot.savePreferences != current.savePreferences else { return }
        savePreferencesStore.save(snapshot.savePreferences)
    }

    private func applyMCPAndLanguageChanges(from current: AppSettingsSnapshot, to snapshot: AppSettingsSnapshot) {
        let mcpPrefs = MCPPreferences(
            enabled: snapshot.mcpServerEnabled,
            port: snapshot.mcpServerPort
        ).normalized()
        let currentMCPPrefs = MCPPreferences(
            enabled: current.mcpServerEnabled,
            port: current.mcpServerPort
        ).normalized()
        if mcpPrefs != currentMCPPrefs {
            mcpPreferencesStore.save(mcpPrefs)
            cachedMCPStatusSnapshot = MCPControllerStatusSnapshot(
                state: cachedMCPStatusSnapshot.state,
                configuredPort: mcpPrefs.port
            )
            if !Self.isRunningUnitTests {
                applyMCPServerPreferences(mcpPrefs)
            }
        }
        if snapshot.appLanguage != current.appLanguage {
            L10n.savePreference(snapshot.appLanguage)
        }
    }
}
