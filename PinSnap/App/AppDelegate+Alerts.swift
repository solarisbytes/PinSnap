import AppKit

extension AppDelegate {
    private static let hasRequestedScreenCaptureKey = "permission.hasRequestedScreenCaptureAccess"

    func showPermissionGuideAlert() {
        guard !isShowingPermissionAlert, !isShowingModalAlert else { return }
        isShowingPermissionAlert = true
        isShowingModalAlert = true
        let hasRequestedSystemAccess = UserDefaults.standard.bool(forKey: Self.hasRequestedScreenCaptureKey)
        let shouldAuthorize: Bool
        do {
            defer {
                isShowingPermissionAlert = false
                isShowingModalAlert = false
            }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "需要屏幕录制权限"
            alert.informativeText =
                "PinSnap 需要屏幕录制权限才能截取屏幕画面，不会上传任何图像内容。\n" +
                "请在随后的系统窗口或系统设置中允许 PinSnap；若授权后权限仍未生效，可能需要重启应用后再试。"
            alert.addButton(withTitle: hasRequestedSystemAccess ? "打开系统设置" : "前往授权")
            alert.addButton(withTitle: "取消")
            shouldAuthorize = alert.runModal() == .alertFirstButtonReturn
        }
        if shouldAuthorize {
            UserDefaults.standard.set(true, forKey: Self.hasRequestedScreenCaptureKey)
            let granted = permissionService.requestAccess()
            if !granted, hasRequestedSystemAccess {
                openPermissionSettings()
            }
        }
        statusBarController?.refreshMenu()
    }

    func showAlert(title: String, message: String) {
        guard !isShowingModalAlert else {
            statusBarController?.showTransientStatusTooltip("\(title)：\(message)")
            return
        }
        isShowingModalAlert = true
        defer { isShowingModalAlert = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    func openPermissionSettings() {
        if !permissionService.openSystemSettings() {
            showAlert(
                title: "无法自动打开系统设置",
                message: "请手动前往“系统设置 → 隐私与安全性 → 屏幕与系统音频录制”（部分系统版本显示为“屏幕录制”），勾选 PinSnap 后重试。"
            )
        }
    }
}
