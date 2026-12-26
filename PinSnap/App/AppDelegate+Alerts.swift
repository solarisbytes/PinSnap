import AppKit

extension AppDelegate {
    func requestFreshScreenCaptureRegistrationIfNeeded() {
        guard permissionPromptCoordinator.consumeFreshRegistrationRequest(),
              !permissionService.isGranted else { return }
        _ = permissionService.requestAccess()
        permissionPromptCoordinator.recordLaunchRegistrationAttempt()
        statusBarController?.refreshMenu()
    }

    func handlePermissionDenied(isManualCheck: Bool = false) {
        switch permissionPromptCoordinator.decideOnPermissionDenied(isManualCheck: isManualCheck) {
        case .requestSystemPrompt:
            _ = permissionService.requestAccess()
            statusBarController?.refreshMenu()
        case .suppressInLaunchDuplicate:
            statusBarController?.showTransientStatusTooltip(L10n.tr("alert.permission.tooltip"))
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
            alert.messageText = L10n.tr("alert.permission.title")
            alert.informativeText =
                L10n.tr("alert.permission.message") +
                L10n.tr("alert.permission.legacyHint")
            alert.addButton(withTitle: L10n.tr("alert.openSystemSettings"))
            alert.addButton(withTitle: L10n.tr("alert.relaunch"))
            alert.addButton(withTitle: L10n.tr("alert.cancel"))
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
                            title: L10n.tr("alert.relaunchFailed.title"),
                            message: L10n.tr("alert.relaunchFailed.message")
                        )
                    } else {
                        self?.isRelaunching = true
                        NSApp.terminate(nil)
                    }
                }
            }
    }

    func showAlert(title: String, message: String) {
        let formattedMessage = L10n.format("common.titleMessage", title, message)
        if let activeSession = captureManager.activeSession, !activeSession.isSaveInProgress {
            activeSession.selectionView.showHint(formattedMessage, duration: 2.4)
            return
        }
        guard !isShowingModalAlert, !captureManager.hasActiveSession else {
            statusBarController?.showTransientStatusTooltip(formattedMessage)
            return
        }
        isShowingModalAlert = true
        defer { isShowingModalAlert = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.tr("alert.ok"))
        alert.runModal()
    }

    func openPermissionSettings() {
        if !permissionService.isGranted {
            _ = permissionService.requestAccess()
        }
        if !permissionService.openSystemSettings() {
            showAlert(
                title: L10n.tr("alert.openSettingsFailed.title"),
                message: L10n.tr("alert.openSettingsFailed.message")
            )
        }
        statusBarController?.refreshMenu()
    }
}
