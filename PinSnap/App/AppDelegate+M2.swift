import AppKit

extension AppDelegate {
    func toggleCopyAsFile() {
        let next = !captureManager.isCopyAsFileEnabled
        captureManager.isCopyAsFileEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.copyAsFileEnabled)
        if !next {
            captureManager.cancelPendingFileCopies()
            cancelPendingCodeCardFileCopy()
            pasteboardService.tempFileStore.cleanupAll()
        }
        statusBarController?.refreshMenu()
    }

    func restoreAllMouseEvents() {
        let restoredCount = pinManager.restoreAllMouseEvents()
        logger.info("恢复鼠标穿透交互完成，恢复贴图数量: \(restoredCount, privacy: .public)")
        let tip = restoredCount > 0 ? "已恢复 \(restoredCount) 个贴图交互" : "没有需要恢复的穿透贴图"
        statusBarController?.showTransientStatusTooltip(tip)
        statusBarController?.refreshMenu()
    }

    func toggleMagnifier() {
        let next = !captureManager.isMagnifierEnabled
        captureManager.isMagnifierEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.magnifierEnabled)
        statusBarController?.refreshMenu()
    }

    func toggleWindowSnapping() {
        let next = !captureManager.isWindowSnappingEnabled
        captureManager.isWindowSnappingEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.windowSnappingEnabled)
        statusBarController?.refreshMenu()
    }

    func toggleAllPinsVisibility() {
        guard !pinManager.items.isEmpty else {
            statusBarController?.showTransientStatusTooltip("当前没有贴图")
            return
        }
        let hidden = pinManager.toggleAllPinsVisibility()
        statusBarController?.showTransientStatusTooltip(hidden ? "已隐藏全部贴图" : "已显示全部贴图")
        statusBarController?.refreshMenu()
    }

    func reopenLastClosedPin() {
        if pinManager.reopenLastClosedPin() != nil {
            statusBarController?.showTransientStatusTooltip("已重新打开最近关闭的贴图")
        } else {
            statusBarController?.showTransientStatusTooltip("没有可恢复的已关闭贴图")
        }
        statusBarController?.refreshMenu()
    }

    func closeAllPins() {
        let count = pinManager.items.count
        guard count > 0 else { return }
        pinManager.closeAll(recordForReopen: true)
        statusBarController?.showTransientStatusTooltip("已关闭 \(count) 个贴图")
        statusBarController?.refreshMenu()
    }

    func openWhiteboard(colorHex: String? = nil, width: Int? = nil, height: Int? = nil) {
        guard let screen = activeMouseScreen() else {
            showAlert(
                title: L10n.tr("whiteboard.error.title", fallback: "白板贴图失败"),
                message: L10n.tr("whiteboard.error.noScreen", fallback: "未找到可用显示器。")
            )
            return
        }
        let saved = whiteboardPreferencesStore.load()
        let effective = WhiteboardPreferences.normalized(
            backgroundColorHex: colorHex,
            width: width,
            height: height,
            fallback: saved
        )
        pinManager.addWhiteboardPin(preferences: effective, on: screen, autoStartAnnotation: true)
    }

    func handleIncomingURLCommand(_ url: URL) {
        do {
            let command = try URLCommandRouter.parse(url)
            logger.info("收到 URL 命令: \(command.logName, privacy: .public)")
            dispatchURLCommand(command)
        } catch let error as URLCommandError {
            logger.error("已拒绝非法 URL 命令: \(error.errorCode, privacy: .public)")
        } catch {
            logger.error("已拒绝非法 URL 命令: invalid")
        }
    }

    private func dispatchURLCommand(_ command: URLCommand) {
        if dispatchPinURLCommand(command) { return }
        switch command {
        case .capture: startImmediateCapture(autoOCR: false)
        case .captureOCR: startImmediateCapture(autoOCR: true)
        case let .delayedCapture(seconds): startDelayedCapture(seconds: seconds)
        case let .openWhiteboard(hex, width, height):
            openWhiteboard(colorHex: hex, width: width, height: height)
        case .openCodeCard:
            openCodeCardFromClipboardOrBlank()
        default: break
        }
    }

    private func dispatchPinURLCommand(_ command: URLCommand) -> Bool {
        switch command {
        case .pinClipboard: handlePinAction()
        case .togglePinsVisibility: toggleAllPinsVisibility()
        case .showAllPins: pinManager.showAllPins()
        case .hideAllPins: pinManager.hideAllPins()
        case .closeAllPins: closeAllPins()
        case .reopenLastClosedPin: reopenLastClosedPin()
        case .restoreAllMouseEvents: restoreAllMouseEvents()
        default: return false
        }
        return true
    }

    func startImmediateCapture(autoOCR: Bool) {
        delayedCaptureController.cancel()
        if autoOCR {
            captureManager.startCaptureForOCR()
        } else {
            captureManager.startCapture()
        }
    }

    func recaptureImmediate(action: LastRegionAction) {
        delayedCaptureController.cancel()
        captureManager.recaptureLastRegion(action: action)
    }

    private func canStartDelayedCapture() -> Bool {
        !captureManager.hasActiveSession
            && !captureManager.isCapturingTransition
            && !captureManager.scrollCaptureCoordinator.isActive
    }

    func startDelayedCapture(seconds: Int?) {
        let targetSeconds = min(max(seconds ?? delayedCaptureSeconds, 1), 15)
        guard canStartDelayedCapture() else {
            statusBarController?.showTransientStatusTooltip("已有截图进行中，请先完成或取消")
            return
        }
        let started = delayedCaptureController.start(
            seconds: targetSeconds,
            canStart: { [weak self] in self?.canStartDelayedCapture() ?? false },
            onComplete: { [weak self] in
                self?.captureManager.startCapture()
            }
        )
        if !started {
            statusBarController?.showTransientStatusTooltip("延时截图已在倒计时中")
        }
    }

    func performQuickSaveFromPin(_ image: CGImage) {
        Task { [weak self, imageSaveService] in
            let result = await imageSaveService.quickSaveAsync(image)
            guard let self else { return }
            switch result {
            case let .saved(url):
                statusBarController?.showTransientStatusTooltip("已保存 \(url.lastPathComponent)")
            case let .needsDirectorySelection(message):
                statusBarController?.showTransientStatusTooltip(message)
                openShortcutSettings(initialTab: .save)
            case let .failed(message):
                showAlert(title: "保存失败", message: message)
            }
        }
    }

    func replacePinFromClipboard(_ item: PinItem) {
        Task { [weak self] in
            guard let self else { return }
            guard let payload = await pasteboardService.readPinPayload() else {
                let message = pasteboardService.lastReadErrorMessage ?? "剪贴板中没有可替换的内容"
                statusBarController?.showTransientStatusTooltip(message)
                return
            }
            guard pinManager.items.contains(where: { $0.id == item.id }),
                  let screen = item.window.screen ?? activeMouseScreen()
            else { return }
            pinManager.replaceContent(of: item, with: payload, on: screen)
        }
    }

    func handleExternalImageDrop(urls: [URL], replacing target: PinItem?) {
        let limited = Array(urls.prefix(PasteboardService.maxExternalDropFiles))
        let truncated = urls.count > PasteboardService.maxExternalDropFiles
        Task { [weak self] in
            guard let self else { return }
            var loadedCount = 0
            var didOpenSourceFile = false
            var lastError: String?
            for (index, url) in limited.enumerated() {
                if target == nil, CodeCardFileLoader.isSupportedSourceFile(url) {
                    if !didOpenSourceFile, await openCodeCard(fromFileURL: url) {
                        didOpenSourceFile = true
                        loadedCount += 1
                    }
                    continue
                }
                let result = await PasteboardService.decodeExternalImageFile(at: url)
                if let image = result.image {
                    guard let screen = target?.window.screen ?? activeMouseScreen() else { continue }
                    if index == 0, let target, pinManager.items.contains(where: { $0.id == target.id }) {
                        pinManager.replaceContent(of: target, with: .image(image), on: screen)
                    } else {
                        pinManager.addClipboardPin(payload: .image(image), on: screen)
                    }
                    loadedCount += 1
                } else {
                    lastError = result.failureMessage
                }
            }
            if truncated {
                statusBarController?.showTransientStatusTooltip(
                    "单次最多拖入 \(PasteboardService.maxExternalDropFiles) 个文件，其余已忽略"
                )
            } else if loadedCount == 0, let lastError {
                statusBarController?.showTransientStatusTooltip(lastError)
            }
        }
    }

    func activeMouseScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main ?? NSScreen.screens.first
    }

    func checkPermission() {
        statusBarController?.refreshMenu()
        if permissionService.isGranted {
            showAlert(title: "权限已生效", message: "屏幕录制权限已开启，可以正常使用截图功能。")
        } else {
            handlePermissionDenied(isManualCheck: true)
        }
    }

    func handlePinAction() {
        if captureManager.activeSession != nil {
            captureManager.pinCurrentSelection()
            return
        }
        if captureManager.scrollCaptureCoordinator.isActive {
            statusBarController?.showTransientStatusTooltip("长截图进行中，请先完成或取消")
            return
        }
        if captureManager.isCapturingTransition { return }
        guard !isReadingClipboardForPin else { return }
        isReadingClipboardForPin = true
        clipboardPinTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isReadingClipboardForPin = false
                self.clipboardPinTask = nil
            }
            await createClipboardPinFromPasteboard()
        }
    }

    private func createClipboardPinFromPasteboard() async {
        guard let payload = await pasteboardService.readPinPayload() else {
            if !Task.isCancelled {
                let message = pasteboardService.lastReadErrorMessage ?? "剪贴板中没有可贴图的内容"
                statusBarController?.showTransientStatusTooltip(message)
                logger.info("剪贴板为空、超限或不支持，未创建贴图")
            }
            return
        }
        guard !Task.isCancelled,
              !captureManager.hasActiveSession,
              !captureManager.isCapturingTransition,
              let screen = activeMouseScreen()
        else { return }
        pinManager.addClipboardPin(payload: payload, on: screen)
    }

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
