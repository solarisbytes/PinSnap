import AppKit

extension AppDelegate {
    func handlePermissionDenied(isManualCheck: Bool = false) {
        switch permissionPromptCoordinator.decideOnPermissionDenied(isManualCheck: isManualCheck) {
        case .requestSystemPrompt:
            _ = permissionService.requestAccess()
            statusBarController?.refreshMenu()
        case .suppressInLaunchDuplicate:
            statusBarController?.showTransientStatusTooltip("请在系统弹窗或系统设置中授予屏幕录制权限")
        case .showGuideAlert:
            showPermissionGuideAlert()
        }
    }

    func showPermissionGuideAlert() {
        guard !isShowingPermissionAlert, !isShowingModalAlert else { return }
        isShowingPermissionAlert = true
        isShowingModalAlert = true
        let response: NSApplication.ModalResponse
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
                "若已勾选或刚从旧版本升级，请先移除旧的 PinSnap 条目再重新勾选，然后点击“重启 PinSnap”。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "重启 PinSnap")
            alert.addButton(withTitle: "取消")
            response = alert.runModal()
        }
        switch response {
        case .alertFirstButtonReturn:
            openPermissionSettings()
        case .alertSecondButtonReturn:
            relaunchApplication()
        default:
            break
        }
        statusBarController?.refreshMenu()
    }

    func relaunchApplication() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared
            .openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] _, err in
                let failed = err != nil
                Task { @MainActor [weak self] in
                    if failed {
                        self?.showAlert(
                            title: "无法自动重启 PinSnap",
                            message: "请从菜单栏退出 PinSnap 后重新打开。"
                        )
                    } else {
                        self?.isRelaunching = true
                        NSApp.terminate(nil)
                    }
                }
            }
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
