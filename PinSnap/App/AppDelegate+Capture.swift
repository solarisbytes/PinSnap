import AppKit

extension AppDelegate {
    func toggleCopyAsFile() {
        let next = !captureManager.isCopyAsFileEnabled
        captureManager.isCopyAsFileEnabled = next
        captureManager.scrollCaptureCoordinator.updateCopyAsFileEnabled(next)
        persistAppPreferences()
        if !next {
            cancelPendingCodeCardFileCopy()
            captureManager.cancelPendingFileCopies()
            pasteboardService.tempFileStore.cleanupAll()
        }
        statusBarController?.refreshMenu()
    }

    func toggleMagnifier() {
        let next = !captureManager.isMagnifierEnabled
        captureManager.isMagnifierEnabled = next
        persistAppPreferences()
        statusBarController?.refreshMenu()
    }

    func toggleWindowSnapping() {
        let next = !captureManager.isWindowSnappingEnabled
        captureManager.isWindowSnappingEnabled = next
        persistAppPreferences()
        statusBarController?.refreshMenu()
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
            && !recordingCoordinator.isSessionActive
            && !recordingRegionSelector.isSelecting
    }

    func startDelayedCapture(seconds: Int?) {
        let targetSeconds = min(max(seconds ?? delayedCaptureSeconds, 1), 15)
        guard canStartDelayedCapture() else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("common.captureInProgress"))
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
            statusBarController?.showTransientStatusTooltip(L10n.tr("capture.delayed.alreadyRunning"))
        }
    }

    func activeMouseScreen() -> NSScreen? {
        ScreenLocator.screenAtMouse()
    }

    func checkPermission() {
        statusBarController?.refreshMenu()
        if permissionService.isGranted {
            showAlert(
                title: L10n.tr("capture.permission.activeTitle"),
                message: L10n.tr("capture.permission.activeMessage")
            )
        } else {
            handlePermissionDenied(isManualCheck: true)
        }
    }
}

extension AppDelegate {
    func handleDelayedCaptureMenuRefresh() {
        statusBarController?.refreshMenu()
        notifyScrollExclusionsChanged()
    }

    func notifyScrollExclusionsChanged() {
        captureManager.scrollCaptureCoordinator.excludedWindowsDidChange()
        recordingCoordinator.excludedWindowsDidChange()
    }

    func setupScrollCaptureCallbacks(excludedWindowNumbers: @escaping () -> [Int]) {
        captureManager.scrollCaptureCoordinator.extraExcludedWindowNumbersProvider = excludedWindowNumbers
        statusBarController?.onToastWindowVisibilityChanged = { [weak self] in self?.notifyScrollExclusionsChanged() }
        captureManager.onPermissionGuideRequested = { [weak self] in
            DispatchQueue.main.async { self?.handlePermissionDenied(isManualCheck: true) }
        }
    }
}
