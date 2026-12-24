import AppKit

struct StatusMenuState {
    var captureShortcut: HotKeyShortcut
    var pinShortcut: HotKeyShortcut
    var permissionGranted: Bool
    var hasActiveSession: Bool
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    // 强引用持有 status item，避免图标被释放。
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let captureItem = NSMenuItem()
    private let pinItem = NSMenuItem()
    private let cancelCaptureItem = NSMenuItem(title: "取消当前截图", action: nil, keyEquivalent: "")
    private let permissionStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    var onCapture: (() -> Void)?
    var onPin: (() -> Void)?
    var onCancelCapture: (() -> Void)?
    var onRestoreMouseEvents: (() -> Void)?
    var onOpenShortcutSettings: (() -> Void)?
    var onOpenPermissionSettings: (() -> Void)?
    var onCheckPermission: (() -> Void)?
    var onQuit: (() -> Void)?
    var stateProvider: (() -> StatusMenuState)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "PinSnap")
            button.image?.isTemplate = true
            button.toolTip = "PinSnap 截图贴图"
        }

        menu.delegate = self
        setupMenu()
        statusItem.menu = menu
        refreshMenu()
    }

    func refreshMenu() {
        guard let state = stateProvider?() else { return }
        captureItem.title = "截图 (\(state.captureShortcut.displayString))"
        pinItem.title = "贴图 (\(state.pinShortcut.displayString))"
        cancelCaptureItem.isEnabled = state.hasActiveSession
        permissionStatusItem.title = state.permissionGranted ? "屏幕录制权限：已授权" : "屏幕录制权限：未授权"
    }

    func menuWillOpen(_: NSMenu) {
        refreshMenu()
    }

    private func setupMenu() {
        captureItem.action = #selector(captureClicked)
        captureItem.target = self
        menu.addItem(captureItem)

        pinItem.action = #selector(pinClicked)
        pinItem.target = self
        menu.addItem(pinItem)

        cancelCaptureItem.action = #selector(cancelCaptureClicked)
        cancelCaptureItem.target = self
        menu.addItem(cancelCaptureItem)
        menu.addItem(.separator())

        let restoreMouseItem = NSMenuItem(title: "取消所有鼠标穿透", action: #selector(restoreMouseClicked), keyEquivalent: "")
        restoreMouseItem.target = self
        menu.addItem(restoreMouseItem)

        let shortcutSettingsItem = NSMenuItem(
            title: "快捷键设置…",
            action: #selector(shortcutSettingsClicked),
            keyEquivalent: ""
        )
        shortcutSettingsItem.target = self
        menu.addItem(shortcutSettingsItem)
        menu.addItem(.separator())

        permissionStatusItem.isEnabled = false
        menu.addItem(permissionStatusItem)

        let openSettingsItem = NSMenuItem(
            title: "打开系统设置（屏幕录制）",
            action: #selector(openPermissionSettingsClicked),
            keyEquivalent: ""
        )
        openSettingsItem.target = self
        menu.addItem(openSettingsItem)

        let checkPermissionItem = NSMenuItem(
            title: "重新检查权限",
            action: #selector(checkPermissionClicked),
            keyEquivalent: ""
        )
        checkPermissionItem.target = self
        menu.addItem(checkPermissionItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 PinSnap", action: #selector(quitClicked), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc
    private func captureClicked() { onCapture?() }
    @objc
    private func pinClicked() { onPin?() }
    @objc
    private func cancelCaptureClicked() { onCancelCapture?() }
    @objc
    private func restoreMouseClicked() { onRestoreMouseEvents?() }
    @objc
    private func shortcutSettingsClicked() { onOpenShortcutSettings?() }
    @objc
    private func openPermissionSettingsClicked() { onOpenPermissionSettings?() }
    @objc
    private func checkPermissionClicked() { onCheckPermission?() }
    @objc
    private func quitClicked() { onQuit?() }
}
