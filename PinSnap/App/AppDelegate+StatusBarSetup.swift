import AppKit

extension AppDelegate {
    func setupStatusBar() {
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
        configureGIFExportMenu(in: controller)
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
        controller.onToggleMCPServer = { [weak self] in self?.toggleMCPServerFromMenu() }
        controller.onRetryMCPServer = { [weak self] in self?.retryMCPServerFromUserClick() }
        controller.onCopyMCPConfig = { [weak self] in self?.copyMCPClientConfigFromMenu() }
        controller.onOpenMCPSettings = { [weak self] in self?.openShortcutSettings(initialTab: .mcp) }
        bindUpdateMenuCallbacks(controller)
        controller.onOpenShortcutSettings = { [weak self] in self?.openShortcutSettings() }
        controller.onOpenPermissionSettings = { [weak self] in self?.openPermissionSettings() }
        controller.onCheckPermission = { [weak self] in self?.checkPermission() }
        controller.onQuit = { NSApp.terminate(nil) }
        statusBarController = controller
    }
}
