import AppKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "App"
    )

    let shortcutStore = ShortcutStore()
    let appPreferencesStore = AppPreferencesStore()
    let capturePreferencesStore = CapturePreferencesStore()
    let savePreferencesStore = SavePreferencesStore()
    let mcpPreferencesStore = MCPPreferencesStore()
    let whiteboardPreferencesStore = WhiteboardPreferencesStore()
    let codeCardPreferencesStore = CodeCardPreferencesStore()
    let launchAtLoginService = SystemLaunchAtLoginService()
    let delayedCaptureController = DelayedCaptureController()
    let permissionService = PermissionService()
    let permissionPromptCoordinator = PermissionPromptCoordinator()
    let pasteboardService = PasteboardService()
    private let screenCaptureService = ScreenCaptureService()
    let ocrService = OCRService()
    lazy var ocrWarmupCoordinator = OCRWarmupCoordinator(ocrService: ocrService)
    lazy var ocrTaskCoordinator = OCRTaskCoordinator(
        ocrService: ocrService,
        pasteboardService: pasteboardService,
        warmupCoordinator: ocrWarmupCoordinator
    )
    let barcodeService = BarcodeService()
    lazy var imageSaveService = ImageSaveService(savePreferencesStore: savePreferencesStore)
    lazy var pinManager = PinManager(preferencesStore: capturePreferencesStore)
    lazy var recordingPreferencesStore = RecordingPreferencesStore()
    lazy var recordingCoordinator = RecordingCoordinator(
        preferencesStore: recordingPreferencesStore,
        savePreferencesStore: savePreferencesStore
    )
    var mcpServerController: MCPServerController?
    var mcpSessionMonitor: MCPSessionStateMonitor?
    var mcpPreferenceTask: Task<Void, Never>?
    var mcpStatusRefreshGeneration: UInt64 = 0
    let hotKeyManager = HotKeyManager()
    lazy var captureManager = CaptureManager(
        permissionService: permissionService,
        screenCaptureService: screenCaptureService,
        pasteboardService: pasteboardService,
        pinManager: pinManager,
        ocrService: ocrService,
        ocrCoordinator: ocrTaskCoordinator,
        barcodeService: barcodeService,
        imageSaveService: imageSaveService,
        preferencesStore: capturePreferencesStore
    )

    let updateService = UpdateService()
    var updatePromptController: UpdatePromptWindowController?
    var updateInstallCoordinator: UpdateInstallCoordinator?
    var quarantineGuidanceController: QuarantineGuidanceWindowController?

    var statusBarController: StatusBarController?
    var shortcutSettingsController: ShortcutSettingsWindowController?
    var codeCardWindowController: CodeCardWindowController?
    var codeCardCopyTask: Task<Void, Never>?
    var codeCardCopyRequestID: UInt64 = 0
    var isReadingClipboardForPin = false
    var clipboardPinTask: Task<Void, Never>?
    var pinBarcodeTask: Task<Void, Never>?
    var pinBarcodeRequestID: UInt64 = 0
    var isShowingPermissionAlert = false
    var isShowingModalAlert = false
    var isRelaunching = false
    var delayedCaptureSeconds = 3

    static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Skip production status bar, global hotkeys, and update timers in the unit-test host to avoid hotkey conflict
        // dialogs blocking CI or polluting the host environment.
        guard !Self.isRunningUnitTests else { return }
        loadPreferences()
        setupPinCallbacks()
        setupCaptureCallbacks()
        setupRecordingCallbacks()
        setupMCPServer()
        setupStatusBar()
        setupUpdateService()
        ocrTaskCoordinator.onRunningStateChanged = { [weak self] _ in
            self?.statusBarController?.refreshMenu()
        }
        ocrWarmupCoordinator.scheduleWarmupIfNeeded()
        if permissionPromptCoordinator.needsFreshRegistration {
            DispatchQueue.main.async { [weak self] in
                self?.requestFreshScreenCaptureRegistrationIfNeeded()
            }
        }
        delayedCaptureController.onStateChanged = { [weak self] _ in self?.handleDelayedCaptureMenuRefresh() }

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
                    title: L10n.tr("hotkey.registerFailed.title"),
                    message: L10n.format(
                        "hotkey.registerFailed.message",
                        failures.joined(separator: L10n.tr("common.listSeparator"))
                    )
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
        ocrWarmupCoordinator.cancelWarmup()
        ocrTaskCoordinator.cancel()
        pinBarcodeTask?.cancel()
        hotKeyManager.stop()
        recordingCoordinator.handleApplicationTermination()
        mcpSessionMonitor?.stopObserving()
        mcpServerController?.shutdownSync()
        captureManager.cancelActiveSession()
        captureManager.cancelPendingFileCopies()
        captureManager.exportPostProcessor.cancelAllAutoSaves()
        captureManager.clearHistory()
        pinManager.closeAll(recordForReopen: false)
        pinManager.clearClosedHistory()
        if !isRelaunching {
            pasteboardService.tempFileStore.cleanupAll()
        }
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard !isRelaunching, let coordinator = updateInstallCoordinator,
              coordinator.shouldPreventInteractiveTermination
        else {
            return .terminateNow
        }
        coordinator.requestRollbackFromTermination()
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool { true }

    private func loadPreferences() {
        let prefs = appPreferencesStore.load()
        captureManager.isMagnifierEnabled = prefs.magnifierEnabled
        captureManager.isWindowSnappingEnabled = prefs.windowSnappingEnabled
        captureManager.isCopyAsFileEnabled = prefs.copyAsFileEnabled
        delayedCaptureSeconds = prefs.delayedCaptureSeconds
        pinManager.defaultPinShadowEnabled = prefs.defaultPinShadowEnabled
        pinManager.defaultPinCornerRadius = prefs.defaultPinCornerRadius
    }

    func currentAppPreferences() -> AppPreferences {
        AppPreferences(
            magnifierEnabled: captureManager.isMagnifierEnabled,
            windowSnappingEnabled: captureManager.isWindowSnappingEnabled,
            copyAsFileEnabled: captureManager.isCopyAsFileEnabled,
            delayedCaptureSeconds: delayedCaptureSeconds, defaultPinShadowEnabled: pinManager.defaultPinShadowEnabled,
            defaultPinCornerRadius: pinManager.defaultPinCornerRadius
        )
    }

    func persistAppPreferences() {
        appPreferencesStore.save(currentAppPreferences())
    }

    private func setupPinCallbacks() {
        pinManager.onCopyImage = { [weak self] image, pointSize in
            guard let self else { return }
            if pasteboardService.writeImage(image, pointSize: pointSize) {
                autoSaveExportedImage(image)
            } else {
                showAlert(title: L10n.tr("common.copyFailedTitle"), message: L10n.tr("common.clipboardWriteFailed"))
            }
        }
        pinManager.onCopyText = { [weak self] text in
            if self?.pasteboardService.writeString(text) == false {
                self?.showAlert(
                    title: L10n.tr("common.copyFailedTitle"),
                    message: L10n.tr("common.clipboardWriteFailed")
                )
            }
        }
        pinManager.onBeautifyCodeText = { [weak self] text in
            self?.openCodeCard(initialCode: text, title: "", language: .auto)
        }
        pinManager.onSaveImage = { [weak self, imageSaveService] image in
            Task { [weak self] in
                let result = await imageSaveService.saveImageWithPanelAsync(image)
                if case let .failed(message) = result {
                    self?.showAlert(title: L10n.tr("common.saveFailedTitle"), message: message)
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
            DispatchQueue.main.async { self?.showAlert(title: L10n.tr("capture.error.title"), message: msg) }
        }
        captureManager.onStatusMessage = { [weak self] msg in
            self?.statusBarController?.showTransientStatusTooltip(msg)
        }
        captureManager.onOCRProgressMessage = { [weak self] msg in
            self?.statusBarController?.showPersistentStatusTooltip(msg)
        }
        captureManager.onOCRProgressDismissed = { [weak self] in
            self?.statusBarController?.hideStatusTooltip()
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
        setupScrollCaptureCallbacks(excludedWindowNumbers: excludedWindowNumbers)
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
        controller.onRecordScreen = { [weak self] in self?.handleRecordScreenAction() }
        controller.onStopRecording = { [weak self] in self?.recordingCoordinator.stopRecording() }
        controller.onToggleRecordCursor = { [weak self] in
            guard let self else { return }
            recordingPreferencesStore.showsCursor.toggle()
            statusBarController?.refreshMenu()
        }
        controller.onDelayedCapture = { [weak self] seconds in self?.startDelayedCapture(seconds: seconds) }
        controller.onCancelDelayedCapture = { [weak self] in self?.delayedCaptureController.cancel() }
        controller.onPin = { [weak self] in self?.handlePinAction() }
        controller.onOpenWhiteboard = { [weak self] in self?.openWhiteboard() }
        controller.onOpenCodeCard = { [weak self] in self?.openCodeCardFromClipboardOrBlank() }
        controller.onCaptureOCR = { [weak self] in self?.startImmediateCapture(autoOCR: true) }
        controller.onRecaptureCopy = { [weak self] in self?.recaptureImmediate(action: .copy) }
        controller.onRecapturePin = { [weak self] in self?.recaptureImmediate(action: .pin) }
        controller.onCancelCapture = { [weak self] in
            guard let self else { return }
            if captureManager.hasActiveSession {
                captureManager.cancelActiveSession()
            } else if ocrTaskCoordinator.isRunning {
                ocrTaskCoordinator.cancel()
                statusBarController?.showTransientStatusTooltip(L10n.tr("common.ocrCancelled"))
            }
        }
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
}

extension AppDelegate {
    private func currentMenuState() -> StatusMenuState {
        StatusMenuState(
            shortcuts: shortcutStore.allShortcuts,
            permissionGranted: permissionService.isGranted,
            hasActiveSession: captureManager.hasActiveSession,
            isOCRInProgress: ocrTaskCoordinator.isRunning,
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
            availableUpdateVersion: updateService.availableUpdate?.displayVersion,
            isRecordingActive: recordingCoordinator.isSessionActive,
            recordingShowsCursor: recordingPreferencesStore.showsCursor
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
        case .recordScreen:
            handleRecordScreenAction()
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
