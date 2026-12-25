import AppKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum PrefKey {
        static let magnifierEnabled = "capture.magnifierEnabled"
        static let windowSnappingEnabled = "capture.windowSnappingEnabled"
        static let copyAsFileEnabled = "capture.copyAsFileEnabled"
    }

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "App"
    )

    private let shortcutStore = ShortcutStore()
    let permissionService = PermissionService()
    let permissionPromptCoordinator = PermissionPromptCoordinator()
    let pasteboardService = PasteboardService()
    private let screenCaptureService = ScreenCaptureService()
    let ocrService = OCRService()
    let barcodeService = BarcodeService()
    private let imageSaveService = ImageSaveService()
    private let pinManager = PinManager()
    private let hotKeyManager = HotKeyManager()
    private lazy var captureManager = CaptureManager(
        permissionService: permissionService,
        screenCaptureService: screenCaptureService,
        pasteboardService: pasteboardService,
        pinManager: pinManager,
        ocrService: ocrService,
        barcodeService: barcodeService,
        imageSaveService: imageSaveService
    )

    let updateService = UpdateService()
    var updatePromptController: UpdatePromptWindowController?
    var updateInstallCoordinator: UpdateInstallCoordinator?

    var statusBarController: StatusBarController?
    private var shortcutSettingsController: ShortcutSettingsWindowController?
    var pinOCRTask: Task<Void, Never>?
    var pinOCRRequestID: UInt64 = 0
    private var isReadingClipboardForPin = false
    private var clipboardPinTask: Task<Void, Never>?
    var pinBarcodeTask: Task<Void, Never>?
    var pinBarcodeRequestID: UInt64 = 0
    var isShowingPermissionAlert = false
    var isShowingModalAlert = false
    var isRelaunching = false

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 单元测试宿主下跳过生产状态栏、全局热键与更新定时器，避免热键冲突弹窗阻塞 CI 或污染宿主环境。
        guard !Self.isRunningUnitTests else { return }
        loadPreferences()
        setupPinCallbacks()
        setupCaptureCallbacks()
        setupStatusBar()
        setupUpdateService()

        let failures = hotKeyManager.start(shortcuts: shortcutStore.allShortcuts)
        hotKeyManager.shouldIgnoreEvent = { [weak self] in
            guard let self else { return false }
            if NSApp.modalWindow != nil || isShowingModalAlert || isShowingPermissionAlert {
                return true
            }
            let frontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            return shortcutStore.shouldIgnoreHotKey(forBundleID: frontBundleID)
        }
        hotKeyManager.onAction = { [weak self] action in
            self?.handleHotKeyAction(action)
        }

        if !failures.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.showAlert(
                    title: "全局快捷键注册失败",
                    message: "以下快捷键可能已被其他应用占用：\(failures.joined(separator: "、"))。请在菜单栏 PinSnap →“快捷键设置”中更换。"
                )
            }
        }
    }

    func applicationWillTerminate(_: Notification) {
        guard !Self.isRunningUnitTests else { return }
        updateService.stop()
        updateInstallCoordinator?.handleApplicationTermination()
        clipboardPinTask?.cancel()
        clipboardPinTask = nil
        pinOCRTask?.cancel()
        pinBarcodeTask?.cancel()
        hotKeyManager.stop()
        captureManager.cancelActiveSession()
        captureManager.cancelPendingFileCopies()
        pinManager.closeAll()
        if !isRelaunching {
            pasteboardService.tempFileStore.cleanupAll()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool { true }

    private func loadPreferences() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: PrefKey.magnifierEnabled) != nil {
            captureManager.isMagnifierEnabled = defaults.bool(forKey: PrefKey.magnifierEnabled)
        }
        if defaults.object(forKey: PrefKey.windowSnappingEnabled) != nil {
            captureManager.isWindowSnappingEnabled = defaults.bool(forKey: PrefKey.windowSnappingEnabled)
        }
        if defaults.object(forKey: PrefKey.copyAsFileEnabled) != nil {
            captureManager.isCopyAsFileEnabled = defaults.bool(forKey: PrefKey.copyAsFileEnabled)
        }
    }

    private func setupPinCallbacks() {
        pinManager.onCopyImage = { [weak self] image, pointSize in
            if self?.pasteboardService.writeImage(image, pointSize: pointSize) == false {
                self?.showAlert(title: "复制失败", message: "写入剪贴板失败，请重试。")
            }
        }
        pinManager.onCopyText = { [weak self] text in
            if self?.pasteboardService.writeString(text) == false {
                self?.showAlert(title: "复制失败", message: "写入剪贴板失败，请重试。")
            }
        }
        pinManager.onSavePNG = { [weak self, imageSaveService] image in
            Task { [weak self] in
                let result = await imageSaveService.savePNGAsync(image)
                if case let .failed(message) = result {
                    self?.showAlert(title: "保存失败", message: message)
                }
            }
        }
        pinManager.onOCR = { [weak self] image in
            self?.runPinOCR(on: image)
        }
        pinManager.onBarcode = { [weak self] image in
            self?.runPinBarcode(on: image)
        }
        pinManager.onMouseThroughChanged = { [weak self] in
            self?.statusBarController?.refreshMenu()
        }
    }

    private func setupCaptureCallbacks() {
        captureManager.onPermissionDenied = { [weak self] in
            // 避免在 Carbon 热键回调栈内同步运行 NSAlert.runModal。
            DispatchQueue.main.async { [weak self] in
                self?.handlePermissionDenied()
            }
        }
        captureManager.onCaptureError = { [weak self] message in
            // 避免在 Carbon 热键回调栈内同步运行 NSAlert.runModal。
            DispatchQueue.main.async { [weak self] in
                self?.showAlert(title: "截图未完成", message: message)
            }
        }
        captureManager.onStatusMessage = { [weak self] message in
            self?.statusBarController?.showTransientStatusTooltip(message)
        }
        captureManager.onBarcodeWebURLDetected = { [weak self] url in
            DispatchQueue.main.async { [weak self] in
                self?.promptToOpenBarcodeURL(url)
            }
        }
        let excludedToastWindowNumbers: () -> [Int] = { [weak self] in
            guard let number = self?.statusBarController?.toastWindowNumber else { return [] }
            return [number]
        }
        captureManager.extraExcludedWindowNumbersProvider = excludedToastWindowNumbers
        captureManager.scrollCaptureCoordinator.extraExcludedWindowNumbersProvider = excludedToastWindowNumbers
    }

    private func setupStatusBar() {
        let controller = StatusBarController()
        controller.stateProvider = { [weak self] in
            self?.currentMenuState() ?? StatusMenuState(
                shortcuts: [.capture: .defaultCapture, .pin: .defaultPin],
                permissionGranted: false,
                hasActiveSession: false
            )
        }
        controller.onCapture = { [weak self] in self?.captureManager.startCapture() }
        controller.onPin = { [weak self] in self?.handlePinAction() }
        controller.onCaptureOCR = { [weak self] in self?.captureManager.startCaptureForOCR() }
        controller.onRecaptureCopy = { [weak self] in self?.captureManager.recaptureLastRegion(action: .copy) }
        controller.onRecapturePin = { [weak self] in self?.captureManager.recaptureLastRegion(action: .pin) }
        controller.onCancelCapture = { [weak self] in self?.captureManager.cancelActiveSession() }
        controller.onRestoreMouseEvents = { [weak self] in self?.restoreAllMouseEvents() }
        controller.onToggleMagnifier = { [weak self] in self?.toggleMagnifier() }
        controller.onToggleWindowSnapping = { [weak self] in self?.toggleWindowSnapping() }
        controller.onToggleCopyAsFile = { [weak self] in self?.toggleCopyAsFile() }
        bindUpdateMenuCallbacks(controller)
        controller.onOpenShortcutSettings = { [weak self] in self?.openShortcutSettings() }
        controller.onOpenPermissionSettings = { [weak self] in self?.openPermissionSettings() }
        controller.onCheckPermission = { [weak self] in self?.checkPermission() }
        controller.onQuit = { NSApp.terminate(nil) }
        statusBarController = controller
    }

    private func currentMenuState() -> StatusMenuState {
        StatusMenuState(
            shortcuts: shortcutStore.allShortcuts,
            permissionGranted: permissionService.isGranted,
            hasActiveSession: captureManager.hasActiveSession,
            mouseTransparentCount: pinManager.mouseTransparentCount,
            magnifierEnabled: captureManager.isMagnifierEnabled,
            windowSnappingEnabled: captureManager.isWindowSnappingEnabled,
            copyAsFileEnabled: captureManager.isCopyAsFileEnabled,
            autoCheckUpdatesEnabled: updateService.autoCheckEnabled,
            isCheckingUpdate: updateService.isChecking,
            isUpdateInstalling: updateInstallCoordinator?.isBusy ?? false,
            currentVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0",
            availableUpdateVersion: updateService.availableUpdate?.displayVersion
        )
    }

    private func handleHotKeyAction(_ action: HotKeyAction) {
        switch action {
        case .capture: captureManager.startCapture()
        case .pin: handlePinAction()
        case .captureLastRegionCopy: captureManager.recaptureLastRegion(action: .copy)
        case .captureLastRegionPin: captureManager.recaptureLastRegion(action: .pin)
        case .captureOCR: captureManager.startCaptureForOCR()
        }
    }

    private func toggleCopyAsFile() {
        let next = !captureManager.isCopyAsFileEnabled
        captureManager.isCopyAsFileEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.copyAsFileEnabled)
        if !next {
            captureManager.cancelPendingFileCopies()
            pasteboardService.tempFileStore.cleanupAll()
        }
        statusBarController?.refreshMenu()
    }

    private func restoreAllMouseEvents() {
        let restoredCount = pinManager.restoreAllMouseEvents()
        logger.info("恢复鼠标穿透交互完成，恢复贴图数量: \(restoredCount, privacy: .public)")
        let tip = restoredCount > 0 ? "已恢复 \(restoredCount) 个贴图交互" : "没有需要恢复的穿透贴图"
        statusBarController?.showTransientStatusTooltip(tip)
        statusBarController?.refreshMenu()
    }

    private func toggleMagnifier() {
        let next = !captureManager.isMagnifierEnabled
        captureManager.isMagnifierEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.magnifierEnabled)
        statusBarController?.refreshMenu()
    }

    private func toggleWindowSnapping() {
        let next = !captureManager.isWindowSnappingEnabled
        captureManager.isWindowSnappingEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.windowSnappingEnabled)
        statusBarController?.refreshMenu()
    }
}

private extension AppDelegate {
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
              !captureManager.isCapturingTransition
        else { return }
        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main ?? NSScreen.screens.first
        else {
            showAlert(title: "贴图失败", message: "未找到可用显示器。")
            return
        }
        pinManager.addClipboardPin(payload: payload, on: screen)
    }

    func openShortcutSettings() {
        if let shortcutSettingsController {
            shortcutSettingsController.reload(
                shortcuts: shortcutStore.allShortcuts,
                ignoredBundleIDs: shortcutStore.ignoredBundleIdentifiers,
                copyAsFileEnabled: captureManager.isCopyAsFileEnabled
            )
            shortcutSettingsController.showWindowAndActivate()
            return
        }
        let controller = ShortcutSettingsWindowController(
            shortcuts: shortcutStore.allShortcuts,
            ignoredBundleIDs: shortcutStore.ignoredBundleIdentifiers,
            copyAsFileEnabled: captureManager.isCopyAsFileEnabled,
            onApply: { [weak self] newShortcuts, newIgnored, copyAsFile in
                guard let self else { return false }
                return applySettings(
                    shortcuts: newShortcuts,
                    ignoredBundleIDs: newIgnored,
                    copyAsFileEnabled: copyAsFile
                )
            }
        )
        controller.onRecordingStateChanged = { [weak self] isRecording in
            guard let self else { return }
            if isRecording {
                hotKeyManager.suspend()
            } else {
                let failures = hotKeyManager.update(
                    shortcuts: shortcutStore.allShortcuts,
                    rollbackOnFailure: false
                )
                if !failures.isEmpty {
                    logger.error("恢复全局热键失败: \(failures.joined(separator: ","), privacy: .public)")
                }
            }
        }
        controller.onClose = { [weak self] in
            self?.shortcutSettingsController = nil
        }
        shortcutSettingsController = controller
        controller.showWindowAndActivate()
    }

    func applySettings(
        shortcuts: [HotKeyAction: HotKeyShortcut],
        ignoredBundleIDs: [String],
        copyAsFileEnabled: Bool
    ) -> Bool {
        let oldShortcuts = shortcutStore.allShortcuts
        let failures = hotKeyManager.update(shortcuts: shortcuts, rollbackOnFailure: true)
        if !failures.isEmpty {
            let rollbackFailures = hotKeyManager.update(shortcuts: oldShortcuts, rollbackOnFailure: false)
            let rollbackMessage = rollbackFailures.isEmpty
                ? "已保留原快捷键。"
                : "且原快捷键（\(rollbackFailures.joined(separator: "、"))）也无法恢复，请在快捷键设置中重新配置。"
            showAlert(
                title: "设置未保存",
                message: "\(failures.joined(separator: "、")) 注册失败，可能与其他应用冲突。本次所有设置修改均未保存。\(rollbackMessage)"
            )
            return false
        }
        for action in HotKeyAction.allCases {
            shortcutStore.setShortcut(shortcuts[action], for: action)
        }
        shortcutStore.ignoredBundleIdentifiers = ignoredBundleIDs
        captureManager.isCopyAsFileEnabled = copyAsFileEnabled
        UserDefaults.standard.set(copyAsFileEnabled, forKey: PrefKey.copyAsFileEnabled)
        if !copyAsFileEnabled {
            captureManager.cancelPendingFileCopies()
            pasteboardService.tempFileStore.cleanupAll()
        }
        statusBarController?.refreshMenu()
        return true
    }
}
