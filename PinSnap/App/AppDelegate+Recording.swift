import AppKit

extension AppDelegate {
    func setupRecordingCallbacks() {
        recordingCoordinator.isScrollCaptureActiveProvider = { [weak self] in
            self?.captureManager.scrollCaptureCoordinator.isActive ?? false
        }
        captureManager.isRecordingActiveProvider = { [weak self] in
            self?.recordingCoordinator.isSessionActive ?? false
        }
        captureManager.onRecordingActiveCaptureBlocked = { [weak self] in
            self?.recordingCoordinator.surfaceHUD()
        }
        recordingCoordinator.isPermissionGrantedProvider = { [weak self] in
            self?.permissionService.isGranted ?? false
        }
        recordingCoordinator.extraExcludedWindowNumbersProvider = { [weak self] in
            guard let self else { return [] }
            var numbers: [Int] = []
            if let toastNumber = statusBarController?.toastWindowNumber { numbers.append(toastNumber) }
            if let delayNumber = delayedCaptureController.overlayWindowNumber { numbers.append(delayNumber) }
            return numbers
        }
        recordingCoordinator.onPermissionDenied = { [weak self] in
            DispatchQueue.main.async { self?.handlePermissionDenied() }
        }
        recordingCoordinator.onErrorMessage = { [weak self] message in
            self?.statusBarController?.showTransientStatusTooltip(message)
        }
        recordingCoordinator.onStatusMessage = { [weak self] message in
            self?.statusBarController?.showTransientStatusTooltip(message)
        }
        recordingCoordinator.onStateChanged = { [weak self] in
            self?.statusBarController?.refreshMenu()
        }
        captureManager.onRecordScreenRequest = { [weak self] request in
            self?.recordingCoordinator.start(request: request)
        }
        // Startup-only orphan sweep in production; unit tests call cleanOrphanPartials on injected temp directories.
        recordingCoordinator.cleanOrphanPartials()
    }

    /// Menu/hotkey entry: while recording surfaces the HUD only; from an active selection records immediately;
    /// otherwise opens normal selection where the Record Screen toolbar button starts recording.
    func handleRecordScreenAction() {
        if recordingCoordinator.isSessionActive {
            recordingCoordinator.surfaceHUD()
            statusBarController?.refreshMenu()
            return
        }
        if captureManager.scrollCaptureCoordinator.isActive {
            statusBarController?.showTransientStatusTooltip(L10n.tr("record.error.conflict"))
            return
        }
        if let session = captureManager.activeSession, !session.isFinished {
            session.handleRecordScreenTrigger()
            return
        }
        delayedCaptureController.cancel()
        captureManager.startCapture()
    }
}
