import AppKit
import CoreGraphics

extension ScrollCaptureCoordinator {
    enum ExportAction {
        case copy
        case pin
        case savePNG
    }

    func bindPanelActions(_ panel: ScrollPreviewPanel) {
        panel.onCopy = { [weak self] in self?.performExport(.copy) }
        panel.onPin = { [weak self] in self?.performExport(.pin) }
        panel.onSavePNG = { [weak self] in self?.performExport(.savePNG) }
        panel.onResume = { [weak self] in self?.resumeSampling() }
        panel.onCancel = { [weak self] in self?.cancel() }
    }

    func runSamplingLoop(
        request: ScrollCaptureRequest,
        worker: ScrollStitchingWorker,
        generation: UInt64
    ) async {
        let capturePixelSize = request.screenPixelSize
        while !Task.isCancelled, isCurrentSession(generation), !isPaused {
            let stepStart = ContinuousClock.now
            let keepGoing = await captureAndStitchStep(
                request: request,
                worker: worker,
                pixelSize: capturePixelSize,
                generation: generation
            )
            if !keepGoing { return }
            let elapsed = stepStart.duration(to: .now)
            let targetInterval = effectivePollInterval()
            let remaining = targetInterval - elapsed
            let sleepDuration = remaining > .milliseconds(10) ? remaining : .milliseconds(10)
            do {
                try await Task.sleep(for: sleepDuration)
            } catch {
                return
            }
        }
    }

    /// Backs off in steps while idle to reduce CPU and battery use; any scroll or state change immediately restores
    /// fast sampling.
    private func effectivePollInterval() -> Duration {
        if consecutiveUnchangedCount >= 10 {
            return max(pollInterval, .milliseconds(200))
        }
        if consecutiveUnchangedCount >= 4 {
            return max(pollInterval, .milliseconds(120))
        }
        return pollInterval
    }

    private func captureAndStitchStep(
        request: ScrollCaptureRequest,
        worker: ScrollStitchingWorker,
        pixelSize: CGSize,
        generation: UInt64
    ) async -> Bool {
        do {
            let regionImage = try await screenCaptureService.captureRegion(
                displayID: request.displayID,
                localSelectionRect: request.localSelectionRect,
                screenSize: request.screenFrame.size,
                screenPixelSize: pixelSize,
                excludingWindowNumbers: currentExcludedWindowNumbers()
            )
            guard !Task.isCancelled, isCurrentSession(generation), !isPaused else { return false }
            let snapshot = await worker.appendRegionImage(regionImage)
            guard !Task.isCancelled, isCurrentSession(generation) else { return false }
            return handleStitchSnapshot(snapshot)
        } catch is CancellationError {
            return false
        } catch {
            guard isCurrentSession(generation) else { return false }
            handleSamplingError(error)
            return false
        }
    }

    private func handleStitchSnapshot(_ snapshot: ScrollStitchingWorker.Snapshot) -> Bool {
        if snapshot.status == .noOverlap {
            consecutiveUnchangedCount = 0
            consecutiveNoOverlapCount += 1
            if consecutiveNoOverlapCount < maxConsecutiveNoOverlapFrames {
                isTransientNoOverlapWarning = true
                borderWindow?.setStatusColor(.systemOrange)
                previewPanel?.updatePreview(
                    thumbnail: nil,
                    width: lastStitchedWidth,
                    height: lastStitchedHeight,
                    status: L10n.tr("scroll.status.realigning"),
                    isWarning: true
                )
                return true
            }
            isTransientNoOverlapWarning = false
            applySnapshot(snapshot)
            needsBaselineReset = true
            isPaused = true
            stopSamplingTask()
            return false
        }
        let hadTransientWarning = isTransientNoOverlapWarning || consecutiveNoOverlapCount > 0
        consecutiveNoOverlapCount = 0
        isTransientNoOverlapWarning = false
        if snapshot.status == .unchanged {
            consecutiveUnchangedCount += 1
            if hadTransientWarning {
                borderWindow?.setStatusColor(.controlAccentColor)
                previewPanel?.updatePreview(
                    thumbnail: nil,
                    width: lastStitchedWidth,
                    height: lastStitchedHeight,
                    status: L10n.tr("scroll.status.aligned"),
                    isWarning: false
                )
            }
        } else {
            consecutiveUnchangedCount = 0
        }
        applySnapshot(snapshot)
        if snapshot.isLimitReached {
            isLimitReached = true
            isPaused = true
            stopSamplingTask()
            return false
        }
        return true
    }

    private func handleSamplingError(_ error: Error) {
        logger.error("Scroll capture frame sampling failed: \(error.localizedDescription, privacy: .public)")
        isPaused = true
        borderWindow?.setStatusColor(.systemOrange)
        previewPanel?.setResumeVisible(true)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: L10n.tr("scroll.status.samplingInterrupted"),
            isWarning: true
        )
    }

    func applySnapshot(_ snapshot: ScrollStitchingWorker.Snapshot) {
        if snapshot.width > 0 { lastStitchedWidth = snapshot.width }
        if snapshot.height > 0 { lastStitchedHeight = snapshot.height }
        if case .limitReached = snapshot.status {
            isLimitReached = true
            previewPanel?.setResumeVisible(false)
        } else if snapshot.status == .noOverlap {
            previewPanel?.setResumeVisible(true)
        }
        guard let panel = previewPanel, let presentation = presentation(for: snapshot) else { return }
        borderWindow?.setStatusColor(presentation.borderColor)
        panel.updatePreview(
            thumbnail: presentation.thumbnail,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: presentation.statusText,
            isWarning: presentation.isWarning
        )
    }

    func performExport(_ action: ExportAction) {
        guard isActive, !isExporting, let request = activeRequest, let worker else { return }
        let wasPausedBeforeExport = isPaused || needsBaselineReset
        isExporting = true
        isPaused = true
        stopSamplingTask()
        prepareUIForExport()
        let generation = sessionGeneration

        exportTask = Task { [weak self] in
            guard let self else { return }
            var recovery: ExportRecovery?
            defer {
                if isCurrentSession(generation) {
                    exportTask = nil
                    isExporting = false
                    previewPanel?.setExportEnabled(true)
                    if wasPausedBeforeExport || needsBaselineReset {
                        isPaused = true
                        previewPanel?.setResumeVisible(!isLimitReached && !isScreenConfigInvalid)
                        if let recovery {
                            previewPanel?.updatePreview(
                                thumbnail: nil,
                                width: lastStitchedWidth,
                                height: lastStitchedHeight,
                                status: recovery.status,
                                isWarning: recovery.isWarning
                            )
                        }
                    } else if let recovery {
                        resumeSampling(statusMessage: recovery.status, statusIsWarning: recovery.isWarning)
                    }
                }
            }
            guard let bundle = await worker.renderExportBundle(
                style: request.exportStyle,
                scale: request.screenScale
            ) else {
                guard isCurrentSession(generation) else { return }
                reportExportError(L10n.tr("scroll.error.renderFailed"))
                recovery = defaultResumeRecovery
                return
            }
            guard !Task.isCancelled, isCurrentSession(generation) else { return }
            recovery = await handleExportBundle(bundle, request: request, action: action, generation: generation)
        }
    }

    private func prepareUIForExport() {
        previewPanel?.setResumeVisible(false)
        previewPanel?.setExportEnabled(false)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: L10n.tr("scroll.status.rendering"),
            isWarning: false
        )
    }

    typealias ExportRecovery = (status: String, isWarning: Bool)

    var defaultResumeRecovery: ExportRecovery? {
        canResumeAfterExport ? (L10n.tr("scroll.status.resumed"), false) : nil
    }

    func reportExportError(_ message: String) {
        previewPanel?.setExportEnabled(true)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: message,
            isWarning: true
        )
        onError?(message)
    }

    private func handleExportBundle(
        _ bundle: ScrollStitchingWorker.ExportBundle,
        request: ScrollCaptureRequest,
        action: ExportAction,
        generation: UInt64
    ) async -> ExportRecovery? {
        switch action {
        case .copy:
            return await handleCopyExport(bundle: bundle, request: request, generation: generation)
        case .pin:
            let size = CGSize(width: bundle.image.width, height: bundle.image.height)
            let targetVisible = currentVisibleFrame(for: request)
            let allVisible = NSScreen.screens.map(\.visibleFrame)
            let frame = PinGeometry.pinFrame(
                pixelSize: size,
                scale: request.screenScale,
                targetVisibleFrame: targetVisible,
                allVisibleFrames: allVisible.isEmpty ? [targetVisible] : allVisible
            )
            pinManager.addPin(
                image: bundle.image,
                frame: frame,
                hasBakedShadow: bundle.didApplyStyle && request.exportStyle.shadowEnabled,
                hasBakedCornerRadius: bundle.didApplyStyle && request.exportStyle.cornerRadius > 0
            )
            finishSession(notify: true)
            onStatusMessage?(L10n.tr("scroll.status.pinned"))
            autoSaveIfNeeded(bundle.image)
            return nil
        case .savePNG:
            return await handleSavePNG(bundle: bundle, generation: generation)
        }
    }

    private func currentVisibleFrame(for request: ScrollCaptureRequest) -> CGRect {
        let matched = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == request.displayID
        }
        return matched?.visibleFrame ?? NSScreen.screens.first?.visibleFrame ?? request.visibleFrame
    }

    private func restorePanelsForExport() {
        borderWindow?.orderFrontRegardless()
        previewPanel?.setExportEnabled(true)
        previewPanel?.orderFrontRegardless()
    }

    func autoSaveIfNeeded(_ image: CGImage) {
        exportPostProcessor.autoSaveIfNeeded(image) { [weak self] result in
            self?.onStatusMessage?(ExportPostProcessor.statusMessage(for: result))
        }
    }

    private func handleSavePNG(
        bundle: ScrollStitchingWorker.ExportBundle,
        generation: UInt64
    ) async -> ExportRecovery? {
        borderWindow?.orderOut(nil)
        previewPanel?.orderOut(nil)
        let result: ImageSaveResult = if let savePNGHandler {
            await savePNGHandler(bundle.image)
        } else {
            await imageSaveService.saveImageWithPanelAsync(bundle.image)
        }
        guard !Task.isCancelled, isCurrentSession(generation) else { return nil }
        switch result {
        case .saved:
            finishSession(notify: true)
            onStatusMessage?(L10n.tr("scroll.status.saved"))
            return nil
        case .cancelled:
            restorePanelsForExport()
            guard canResumeAfterExport else {
                previewPanel?.updatePreview(
                    thumbnail: nil,
                    width: bundle.stitchedWidth,
                    height: bundle.stitchedHeight,
                    status: L10n.tr("scroll.status.saveCancelled"),
                    isWarning: false
                )
                return nil
            }
            return (L10n.tr("scroll.status.resumed"), false)
        case let .failed(message):
            restorePanelsForExport()
            guard canResumeAfterExport else {
                reportExportError(message)
                return nil
            }
            onError?(message)
            return (L10n.tr("scroll.status.resumedAfterFailedSave"), true)
        }
    }
}
