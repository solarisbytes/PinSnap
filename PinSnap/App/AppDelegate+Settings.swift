import AppKit

extension AppDelegate {
    func openShortcutSettings(initialTab: SettingsTab = .general) {
        let snapshot = currentSettingsSnapshot()
        if let shortcutSettingsController {
            shortcutSettingsController.reload(snapshot: snapshot)
            shortcutSettingsController.showWindowAndActivate(tab: initialTab)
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
                    logger.error("恢复全局热键失败: \(failures.joined(separator: ","), privacy: .public)")
                }
            }
        }
        controller.onClose = { [weak self] in self?.shortcutSettingsController = nil }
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
            savePreferences: savePreferencesStore.load(),
            appLanguage: L10n.loadPreference(),
            whiteboardPreferences: whiteboardPreferencesStore.load()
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
            showAlert(title: "设置未保存", message: "默认保存目录无效或无法授权，请重新选择本地目录。")
            return false
        }
        let failures = hotKeyManager.update(shortcuts: snapshot.shortcuts, rollbackOnFailure: true)
        if !failures.isEmpty {
            let rollbackMessage = hotKeyManager.lastUpdateRolledBackCleanly
                ? "已保留原快捷键。"
                : "且原快捷键也无法完全恢复，请在快捷键设置中重新配置。"
            showAlert(
                title: "设置未保存",
                message: "\(failures.joined(separator: "、")) 注册失败，可能与其他应用冲突。本次所有设置修改均未保存。\(rollbackMessage)"
            )
            return false
        }
        for action in HotKeyAction.allCases {
            shortcutStore.setShortcut(snapshot.shortcuts[action], for: action)
        }
        shortcutStore.ignoredBundleIdentifiers = snapshot.ignoredBundleIDs
        let defaults = UserDefaults.standard
        captureManager.isCopyAsFileEnabled = snapshot.copyAsFileEnabled
        captureManager.isMagnifierEnabled = snapshot.magnifierEnabled
        captureManager.isWindowSnappingEnabled = snapshot.windowSnappingEnabled
        updateService.setAutoCheckEnabled(snapshot.autoCheckUpdatesEnabled)
        delayedCaptureSeconds = min(max(snapshot.delayedCaptureSeconds, 1), 15)
        pinManager.setDefaultShadowEnabled(snapshot.defaultPinShadowEnabled, applyToExisting: false)
        savePreferencesStore.save(snapshot.savePreferences)
        whiteboardPreferencesStore.save(snapshot.whiteboardPreferences)
        L10n.savePreference(snapshot.appLanguage)
        commitDirectoryChange(snapshot.defaultDirectoryChange, prepared: preparedBookmark)
        defaults.set(snapshot.copyAsFileEnabled, forKey: PrefKey.copyAsFileEnabled)
        defaults.set(snapshot.magnifierEnabled, forKey: PrefKey.magnifierEnabled)
        defaults.set(snapshot.windowSnappingEnabled, forKey: PrefKey.windowSnappingEnabled)
        defaults.set(delayedCaptureSeconds, forKey: PrefKey.delayedCaptureSeconds)
        defaults.set(snapshot.defaultPinShadowEnabled, forKey: PrefKey.defaultPinShadowEnabled)
        if !snapshot.copyAsFileEnabled {
            captureManager.cancelPendingFileCopies()
            cancelPendingCodeCardFileCopy()
            pasteboardService.tempFileStore.cleanupAll()
        }
        statusBarController?.refreshMenu()
        return true
    }
}
