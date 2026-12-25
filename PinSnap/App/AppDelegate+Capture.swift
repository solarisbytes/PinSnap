import AppKit

extension AppDelegate {
    func toggleCopyAsFile() {
        let next = !captureManager.isCopyAsFileEnabled
        captureManager.isCopyAsFileEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.copyAsFileEnabled)
        if !next {
            captureManager.cancelPendingFileCopies()
            cancelPendingCodeCardFileCopy()
            pasteboardService.tempFileStore.cleanupAll()
        }
        statusBarController?.refreshMenu()
    }

    func toggleMagnifier() {
        let next = !captureManager.isMagnifierEnabled
        captureManager.isMagnifierEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.magnifierEnabled)
        statusBarController?.refreshMenu()
    }

    func toggleWindowSnapping() {
        let next = !captureManager.isWindowSnappingEnabled
        captureManager.isWindowSnappingEnabled = next
        UserDefaults.standard.set(next, forKey: PrefKey.windowSnappingEnabled)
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
            statusBarController?.showTransientStatusTooltip("已有截图进行中，请先完成或取消")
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
            statusBarController?.showTransientStatusTooltip("延时截图已在倒计时中")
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
            showAlert(title: "权限已生效", message: "屏幕录制权限已开启，可以正常使用截图功能。")
        } else {
            handlePermissionDenied(isManualCheck: true)
        }
    }
}
