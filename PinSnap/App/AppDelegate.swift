import AppKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    enum PrefKey {
        static let magnifierEnabled = "capture.magnifierEnabled"
        static let windowSnappingEnabled = "capture.windowSnappingEnabled"
        static let copyAsFileEnabled = "capture.copyAsFileEnabled"
        static let delayedCaptureSeconds = "capture.delayedSeconds"
        static let defaultPinShadowEnabled = "pin.defaultShadowEnabled"
    }

    let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "App"
    )

    let shortcutStore = ShortcutStore()
    let capturePreferencesStore = CapturePreferencesStore()
    let savePreferencesStore = SavePreferencesStore()
    let whiteboardPreferencesStore = WhiteboardPreferencesStore()
    let codeCardPreferencesStore = CodeCardPreferencesStore()
    let launchAtLoginService = SystemLaunchAtLoginService()
    let delayedCaptureController = DelayedCaptureController()
    let permissionService = PermissionService()
    let permissionPromptCoordinator = PermissionPromptCoordinator()
    let pasteboardService = PasteboardService()
    private let screenCaptureService = ScreenCaptureService()
    let ocrService = OCRService()
    let barcodeService = BarcodeService()
    lazy var imageSaveService = ImageSaveService(savePreferencesStore: savePreferencesStore)
    lazy var pinManager = PinManager(preferencesStore: capturePreferencesStore)
    let hotKeyManager = HotKeyManager()
    lazy var captureManager = CaptureManager(
        permissionService: permissionService,
        screenCaptureService: screenCaptureService,
        pasteboardService: pasteboardService,
        pinManager: pinManager,
        ocrService: ocrService,
        barcodeService: barcodeService,
        imageSaveService: imageSaveService,
        preferencesStore: capturePreferencesStore
    )

    let updateService = UpdateService()
    var updatePromptController: UpdatePromptWindowController?
    var updateInstallCoordinator: UpdateInstallCoordinator?

    var statusBarController: StatusBarController?
    var shortcutSettingsController: ShortcutSettingsWindowController?
    var codeCardWindowController: CodeCardWindowController?
    var codeCardCopyTask: Task<Void, Never>?
    var codeCardCopyRequestID: UInt64 = 0
    var pinOCRTask: Task<Void, Never>?
    var pinOCRRequestID: UInt64 = 0
    var isReadingClipboardForPin = false
    var clipboardPinTask: Task<Void, Never>?
    var pinBarcodeTask: Task<Void, Never>?
    var pinBarcodeRequestID: UInt64 = 0
    var isShowingPermissionAlert = false
    var isShowingModalAlert = false
    var isRelaunching = false
    var delayedCaptureSeconds = 3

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
        delayedCaptureController.onStateChanged = { [weak self] _ in
            self?.statusBarController?.refreshMenu()
        }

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
                    message: "以下快捷键可能已被其他应用占用：\(failures.joined(separator: "、"))。请在菜单栏 PinSnap →“偏好设置”中更换。"
                )
            }
        }
    }

    func applicationWillTerminate(_: Notification) {
        guard !Self.isRunningUnitTests else { return }
        updateService.stop()
        updateInstallCoordinator?.handleApplicationTermination()
        delayedCaptureController.cancel()
        clipboardPinTask?.cancel()
        clipboardPinTask = nil
        cancelPendingCodeCardFileCopy()
        codeCardWindowController?.close()
        codeCardWindowController = nil
        pinOCRTask?.cancel()
        pinBarcodeTask?.cancel()
        hotKeyManager.stop()
        captureManager.cancelActiveSession()
        captureManager.cancelPendingFileCopies()
        captureManager.clearHistory()
        pinManager.closeAll(recordForReopen: false)
        pinManager.clearClosedHistory()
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
        if defaults.object(forKey: PrefKey.delayedCaptureSeconds) != nil {
            delayedCaptureSeconds = min(max(defaults.integer(forKey: PrefKey.delayedCaptureSeconds), 1), 15)
        }
        if defaults.object(forKey: PrefKey.defaultPinShadowEnabled) != nil {
            pinManager.defaultPinShadowEnabled = defaults.bool(forKey: PrefKey.defaultPinShadowEnabled)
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
        pinManager.onBeautifyCodeText = { [weak self] text in
            self?.openCodeCard(initialCode: text, title: "", language: .auto)
        }
        pinManager.onSavePNG = { [weak self, imageSaveService] image in
            Task { [weak self] in
                let result = await imageSaveService.saveImageWithPanelAsync(image)
                if case let .failed(message) = result {
                    self?.showAlert(title: "保存失败", message: message)
                }
            }
        }
        pinManager.onSaveImage = { [weak self, imageSaveService] image in
            Task { [weak self] in
                let result = await imageSaveService.saveImageWithPanelAsync(image)
                if case let .failed(message) = result {
                    self?.showAlert(title: "保存失败", message: message)
                }
            }
        }
        pinManager.onQuickSaveImage = { [weak self] image in
            self?.performQuickSaveFromPin(image)
        }
        pinManager.onOCR = { [weak self] image in self?.runPinOCR(on: image) }
        pinManager.onBarcode = { [weak self] image in self?.runPinBarcode(on: image) }
        pinManager.onReplaceFromClipboard = { [weak self] item in self?.replacePinFromClipboard(item) }
        pinManager.onDropExternalImageFiles = { [weak self] urls, target in
            self?.handleExternalImageDrop(urls: urls, replacing: target)
        }
        pinManager.onMouseThroughChanged = { [weak self] in self?.statusBarController?.refreshMenu() }
        pinManager.onPinsStateChanged = { [weak self] in self?.statusBarController?.refreshMenu() }
    }

    private func setupCaptureCallbacks() {
        captureManager.onPermissionDenied = { [weak self] in
            DispatchQueue.main.async { self?.handlePermissionDenied() }
        }
        captureManager.onCaptureError = { [weak self] msg in
            DispatchQueue.main.async { self?.showAlert(title: "截图未完成", message: msg) }
        }
        captureManager.onStatusMessage = { [weak self] msg in
            self?.statusBarController?.showTransientStatusTooltip(msg)
        }
        captureManager.onBarcodeWebURLDetected = { [weak self] url in
            DispatchQueue.main.async { self?.promptToOpenBarcodeURL(url) }
        }
        delayedCaptureController.registerGlobalEscape = { [weak self] onEscape in
            self?.hotKeyManager.registerTemporaryEscape(onEscape: onEscape) ?? false
        }
        delayedCaptureController.unregisterGlobalEscape = { [weak self] in
            self?.hotKeyManager.unregisterTemporaryEscape()
        }
        let excludedWindowNumbers: () -> [Int] = { [weak self] in
            var result: [Int] = []
            if let toastNumber = self?.statusBarController?.toastWindowNumber {
                result.append(toastNumber)
            }
            if let delayNumber = self?.delayedCaptureController.overlayWindowNumber {
                result.append(delayNumber)
            }
            return result
        }
        captureManager.extraExcludedWindowNumbersProvider = excludedWindowNumbers
        captureManager.scrollCaptureCoordinator.extraExcludedWindowNumbersProvider = excludedWindowNumbers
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
        controller.onCapture = { [weak self] in self?.startImmediateCapture(autoOCR: false) }
        controller.onDelayedCapture = { [weak self] seconds in self?.startDelayedCapture(seconds: seconds) }
        controller.onCancelDelayedCapture = { [weak self] in self?.delayedCaptureController.cancel() }
        controller.onPin = { [weak self] in self?.handlePinAction() }
        controller.onOpenWhiteboard = { [weak self] in self?.openWhiteboard() }
        controller.onOpenCodeCard = { [weak self] in self?.openCodeCardFromClipboardOrBlank() }
        controller.onCaptureOCR = { [weak self] in self?.startImmediateCapture(autoOCR: true) }
        controller.onRecaptureCopy = { [weak self] in self?.recaptureImmediate(action: .copy) }
        controller.onRecapturePin = { [weak self] in self?.recaptureImmediate(action: .pin) }
        controller.onCancelCapture = { [weak self] in self?.captureManager.cancelActiveSession() }
        controller.onTogglePinsVisibility = { [weak self] in self?.toggleAllPinsVisibility() }
        controller.onReopenClosedPin = { [weak self] in self?.reopenLastClosedPin() }
        controller.onCloseAllPins = { [weak self] in self?.closeAllPins() }
        controller.onRestoreMouseEvents = { [weak self] in self?.restoreAllMouseEvents() }
        controller.onDropExternalImageFiles = { [weak self] urls in
            self?.handleExternalImageDrop(urls: urls, replacing: nil)
        }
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
            pinCount: pinManager.items.count,
            arePinsHidden: pinManager.arePinsHidden,
            canReopenClosedPin: pinManager.canReopenLastClosedPin,
            hasClipboardTextForCodeCard: pasteboardService.hasPlainTextOnPasteboard(),
            isDelayedCaptureCountingDown: delayedCaptureController.isCountingDown,
            delayedCaptureSeconds: delayedCaptureSeconds,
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

    func handleHotKeyAction(_ action: HotKeyAction) {
        if handlePinHotKeyAction(action) { return }
        switch action {
        case .capture: startImmediateCapture(autoOCR: false)
        case .captureLastRegionCopy: recaptureImmediate(action: .copy)
        case .captureLastRegionPin: recaptureImmediate(action: .pin)
        case .captureOCR: startImmediateCapture(autoOCR: true)
        case .delayedCapture:
            if delayedCaptureController.isCountingDown {
                delayedCaptureController.cancel()
            } else {
                startDelayedCapture(seconds: nil)
            }
        default: break
        }
    }

    private func handlePinHotKeyAction(_ action: HotKeyAction) -> Bool {
        switch action {
        case .pin: handlePinAction()
        case .togglePinsVisibility: toggleAllPinsVisibility()
        case .restoreAllMouseEvents: restoreAllMouseEvents()
        case .reopenLastClosedPin: reopenLastClosedPin()
        case .openWhiteboard: openWhiteboard()
        case .openCodeCard: openCodeCardFromClipboardOrBlank()
        default: return false
        }
        return true
    }

    func application(_: NSApplication, open urls: [URL]) {
        for url in urls {
            handleIncomingURLCommand(url)
        }
    }
}
