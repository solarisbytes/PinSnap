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
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main ?? NSScreen.screens.first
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
