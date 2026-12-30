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
        captureManager.isRecordingSelectionActiveProvider = { [weak self] in
            self?.recordingRegionSelector.isSelecting ?? false
        }
        recordingRegionSelector.windowSnappingEnabledProvider = { [weak self] in
            self?.captureManager.isWindowSnappingEnabled ?? false
        }
        recordingRegionSelector.onSelection = { [weak self] request in
            self?.recordingCoordinator.start(request: request)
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
        // Startup-only orphan sweep in production; unit tests call cleanOrphanPartials on injected temp directories.
        recordingCoordinator.cleanOrphanPartials()

        setupGIFExportCallbacks()
    }

    /// Menu/hotkey entry: while recording surfaces the HUD; while choosing a recording region keeps that overlay
    /// foremost; otherwise opens the dedicated recording region selector.
    func handleRecordScreenAction() {
        if recordingCoordinator.isSessionActive {
            recordingCoordinator.surfaceHUD()
            statusBarController?.refreshMenu()
            return
        }
        if recordingRegionSelector.isSelecting {
            recordingRegionSelector.surface()
            return
        }
        if captureManager.scrollCaptureCoordinator.isActive {
            statusBarController?.showTransientStatusTooltip(L10n.tr("record.error.conflict"))
            return
        }
        if let session = captureManager.activeSession, !session.isFinished {
            session.selectionView.showHint(L10n.tr("record.hint.captureActive"), duration: 2.0)
            return
        }
        if captureManager.hasActiveSession || captureManager.isCapturingTransition {
            statusBarController?.showTransientStatusTooltip(L10n.tr("record.hint.captureActive"))
            return
        }
        guard permissionService.isGranted else {
            handlePermissionDenied()
            return
        }
        delayedCaptureController.cancel()
        guard recordingRegionSelector.beginSelection() else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("capture.error.noScreen"))
            return
        }
    }
}
