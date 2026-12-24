import AppKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "App"
    )

    private let shortcutStore = ShortcutStore()
    private let permissionService = PermissionService()
    private let pasteboardService = PasteboardService()
    private let screenCaptureService = ScreenCaptureService()
    private let pinManager = PinManager()
    private let hotKeyManager = HotKeyManager()
    private lazy var captureManager = CaptureManager(
        permissionService: permissionService,
        screenCaptureService: screenCaptureService,
        pasteboardService: pasteboardService,
        pinManager: pinManager
    )

    private var statusBarController: StatusBarController?
    private var shortcutSettingsController: ShortcutSettingsWindowController?

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupCaptureCallbacks()
        setupStatusBar()

        let failures = hotKeyManager.start(
            capture: shortcutStore.captureShortcut,
            pin: shortcutStore.pinShortcut
        )
        hotKeyManager.onCaptureHotKey = { [weak self] in
            self?.captureManager.startCapture()
        }
        hotKeyManager.onPinHotKey = { [weak self] in
            self?.handlePinHotKey()
        }

        if !failures.isEmpty {
            showAlert(
                title: "全局快捷键注册失败",
                message: "以下快捷键可能已被其他应用占用：\(failures.joined(separator: "、"))。请在菜单栏 PinSnap →“快捷键设置”中更换。"
            )
        }
    }

    func applicationWillTerminate(_: Notification) {
        hotKeyManager.stop()
        captureManager.cancelActiveSession()
        pinManager.closeAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool {
        true
    }

    private func setupCaptureCallbacks() {
        captureManager.onPermissionDenied = { [weak self] in
            // 避免在 Carbon 热键回调栈内与系统权限弹窗叠加同步 runModal。
            DispatchQueue.main.async { [weak self] in
                self?.showPermissionGuideAlert()
            }
        }
        captureManager.onCaptureError = { [weak self] message in
            self?.showAlert(title: "截图未完成", message: message)
        }
    }

    private func setupStatusBar() {
        let controller = StatusBarController()
        controller.stateProvider = { [weak self] in
            StatusMenuState(
                captureShortcut: self?.shortcutStore.captureShortcut ?? .defaultCapture,
                pinShortcut: self?.shortcutStore.pinShortcut ?? .defaultPin,
                permissionGranted: self?.permissionService.isGranted ?? false,
                hasActiveSession: self?.captureManager.activeSession != nil
            )
        }
        controller.onCapture = { [weak self] in self?.captureManager.startCapture() }
        controller.onPin = { [weak self] in
            guard let self else { return }
            if captureManager.activeSession != nil {
                captureManager.pinCurrentSelection()
            } else {
                showAlert(title: "剪贴板贴图", message: "剪贴板直接贴图将在阶段 2 提供。当前可在截图框选后按 F3 或选择菜单“贴图”将选区贴到屏幕。")
            }
        }
        controller.onCancelCapture = { [weak self] in self?.captureManager.cancelActiveSession() }
        controller.onRestoreMouseEvents = { [weak self] in
            guard let self else { return }
            let restoredCount = pinManager.restoreAllMouseEvents()
            logger.info("恢复鼠标穿透交互完成，恢复贴图数量: \(restoredCount, privacy: .public)")
            statusBarController?.refreshMenu()
        }
        controller.onOpenShortcutSettings = { [weak self] in self?.openShortcutSettings() }
        controller.onOpenPermissionSettings = { [weak self] in self?.openPermissionSettings() }
        controller.onCheckPermission = { [weak self] in
            guard let self else { return }
            statusBarController?.refreshMenu()
            if permissionService.isGranted {
                showAlert(title: "权限已生效", message: "屏幕录制权限已开启，可以正常使用截图功能。")
            } else {
                showPermissionGuideAlert()
            }
        }
        controller.onQuit = { NSApp.terminate(nil) }
        statusBarController = controller
    }

    private func handlePinHotKey() {
        if captureManager.activeSession != nil {
            captureManager.pinCurrentSelection()
        } else {
            // 剪贴板图像/颜色/文本贴图属于阶段 2 范围。
            logger.info("非截图状态下的剪贴板贴图属于阶段 2，本次忽略 F3")
        }
    }

    private func openShortcutSettings() {
        if let shortcutSettingsController {
            shortcutSettingsController.reload(
                capture: shortcutStore.captureShortcut,
                pin: shortcutStore.pinShortcut
            )
            shortcutSettingsController.showWindowAndActivate()
            return
        }
        let controller = ShortcutSettingsWindowController(
            capture: shortcutStore.captureShortcut,
            pin: shortcutStore.pinShortcut,
            onApply: { [weak self] newCapture, newPin in
                guard let self else { return false }
                return applyShortcuts(capture: newCapture, pin: newPin)
            }
        )
        controller.onClose = { [weak self] in
            self?.shortcutSettingsController = nil
        }
        shortcutSettingsController = controller
        controller.showWindowAndActivate()
    }

    private func applyShortcuts(capture: HotKeyShortcut, pin: HotKeyShortcut) -> Bool {
        let oldCapture = shortcutStore.captureShortcut
        let oldPin = shortcutStore.pinShortcut
        let failures = hotKeyManager.update(capture: capture, pin: pin)
        if !failures.isEmpty {
            // 回滚到之前可用的快捷键，并如实反馈回滚是否成功。
            let rollbackFailures = hotKeyManager.update(capture: oldCapture, pin: oldPin)
            let rollbackMessage = rollbackFailures.isEmpty
                ? "已保留原快捷键。"
                : "且原快捷键（\(rollbackFailures.joined(separator: "、"))）也无法恢复，请在快捷键设置中重新配置。"
            showAlert(
                title: "快捷键设置未保存",
                message: "\(failures.joined(separator: "、")) 注册失败，可能与其他应用冲突。\(rollbackMessage)"
            )
            return false
        }
        shortcutStore.captureShortcut = capture
        shortcutStore.pinShortcut = pin
        statusBarController?.refreshMenu()
        return true
    }

    private func openPermissionSettings() {
        if !permissionService.openSystemSettings() {
            showAlert(
                title: "无法自动打开系统设置",
                message: "请手动前往“系统设置 → 隐私与安全性 → 屏幕与系统音频录制”（部分系统版本显示为“屏幕录制”），勾选 PinSnap 后重试。"
            )
        }
    }

    private func showPermissionGuideAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "需要屏幕录制权限"
        alert.informativeText = "PinSnap 需要屏幕录制权限才能截取屏幕画面，不会上传任何图像内容。\n请在系统设置中允许 PinSnap；若授权后权限仍未生效，可能需要重启应用后再试。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            openPermissionSettings()
        }
        statusBarController?.refreshMenu()
    }

    private func showAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
