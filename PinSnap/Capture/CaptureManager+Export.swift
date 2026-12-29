import AppKit

extension CaptureManager {
    func handleSavePNG(from session: CaptureSession) {
        guard activeSession === session, !session.isSaveInProgress else { return }
        let prefs = imageSaveService.savePreferencesStore.load()
        let snapshot = session.makeExportSourceSnapshot(preferHDRHEIC: prefs.preferHDRHEIC)
        guard let fallbackSDR = snapshot?.sdrImage ?? session.croppedImage() else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }

        if let savePNGHandler {
            if let snapshot {
                presentHDRDowngradeHintIfNeeded(
                    session: session,
                    snapshot: snapshot,
                    destination: .savePanel,
                    targetFormat: snapshot.initialSaveFormat(defaultFormat: prefs.defaultFormat)
                )
            }
            runPanelSave(from: session) { [savePNGHandler] in
                await savePNGHandler(fallbackSDR)
            }
            return
        }

        guard let snapshot else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }
        let initialFormat = snapshot.initialSaveFormat(defaultFormat: prefs.defaultFormat)
        runPanelSave(from: session) {
            await self.imageSaveService.saveDeferredWithPanelAsync(
                initialFormat: initialFormat,
                onFormatResolved: { targetFormat in
                    self.presentHDRDowngradeHintIfNeeded(
                        session: session,
                        snapshot: snapshot,
                        destination: .savePanel,
                        targetFormat: targetFormat
                    )
                },
                renderer: { targetFormat in
                    try snapshot.render(destination: .savePanel, targetFormat: targetFormat)
                }
            )
        }
    }

    private func runPanelSave(
        from session: CaptureSession,
        operation: @escaping @MainActor () async -> ImageSaveResult
    ) {
        // The save panel sits below .screenSaver by default, so temporarily hide all overlays before presenting it to
        // avoid a blocked, unresponsive dialog.
        guard !session.isSaveInProgress else { return }
        let previousLevels = session.overlayWindows.map(\.level)
        barcodeRequestID &+= 1
        barcodeTask?.cancel()
        barcodeTask = nil
        session.isSaveInProgress = true
        session.selectionView.toolbarView.dismissTransientUI()
        for window in session.overlayWindows {
            window.level = .normal
            window.orderOut(nil)
        }
        savePNGTask?.cancel()
        savePNGRequestID &+= 1
        let requestID = savePNGRequestID
        savePNGTask = Task { [weak self, weak session] in
            defer {
                if let self, self.savePNGRequestID == requestID {
                    self.savePNGTask = nil
                }
            }
            let result = await operation()
            guard let self, let session else { return }
            session.isSaveInProgress = false
            guard activeSession === session, !session.isFinished else { return }
            switch result {
            case .saved:
                session.finish(reason: .savePNG)
            case .cancelled:
                restoreOverlay(session, levels: previousLevels)
            case let .failed(message):
                session.selectionView.showHint(message)
                restoreOverlay(session, levels: previousLevels)
            }
        }
    }

    private func restoreOverlay(_ session: CaptureSession, levels: [NSWindow.Level]) {
        for (index, window) in session.overlayWindows.enumerated() {
            if index < levels.count { window.level = levels[index] }
            if window === session.overlayWindow {
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFront(nil)
            }
        }
        session.overlayWindow.makeFirstResponder(session.selectionView)
    }

    func handleQuickSave(from session: CaptureSession) {
        guard activeSession === session, !session.isSaveInProgress else { return }
        let prefs = imageSaveService.savePreferencesStore.load()
        let snapshot = session.makeExportSourceSnapshot(preferHDRHEIC: prefs.preferHDRHEIC)
        guard let cropped = snapshot?.sdrImage ?? session.croppedImage() else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }
        let action = makeQuickSaveAction(session: session, cropped: cropped, snapshot: snapshot)
        startQuickSave(from: session, action: action)
    }

    private func makeQuickSaveAction(
        session: CaptureSession,
        cropped: CGImage,
        snapshot: CaptureExportSourceSnapshot?
    ) -> @MainActor () async -> QuickSaveResult {
        let prefs = imageSaveService.savePreferencesStore.load()
        if let quickSaveHandler {
            return { await quickSaveHandler(cropped) }
        }
        guard let snapshot else {
            return { await self.imageSaveService.quickSaveAsync(cropped) }
        }
        let initialFormat = snapshot.initialSaveFormat(defaultFormat: prefs.defaultFormat)
        presentHDRDowngradeHintIfNeeded(
            session: session,
            snapshot: snapshot,
            destination: .quickSave,
            targetFormat: initialFormat
        )
        return {
            await self.imageSaveService.quickSaveAsync(initialFormat: initialFormat) { targetFormat in
                try snapshot.render(destination: .quickSave, targetFormat: targetFormat)
            }
        }
    }

    private func startQuickSave(
        from session: CaptureSession,
        action: @escaping @MainActor () async -> QuickSaveResult
    ) {
        session.isSaveInProgress = true
        quickSaveRequestID &+= 1
        let requestID = quickSaveRequestID
        quickSaveTask?.cancel()
        quickSaveTask = Task { [weak self, weak session] in
            defer {
                if let self, self.quickSaveRequestID == requestID {
                    self.quickSaveTask = nil
                }
            }
            let result = await action()
            guard let self, let session else { return }
            session.isSaveInProgress = false
            guard !Task.isCancelled, quickSaveRequestID == requestID else { return }
            switch result {
            case let .saved(url):
                if activeSession === session, !session.isFinished {
                    session.finish(reason: .savePNG)
                    onStatusMessage?(L10n.format("common.savedPath", url.lastPathComponent))
                }
            case let .needsDirectorySelection(message), let .failed(message):
                guard activeSession === session, !session.isFinished else { return }
                session.selectionView.showHint(message, duration: 2.2)
            }
        }
    }

    func pinCurrentSelection() {
        guard let session = activeSession else { return }
        guard !session.isSaveInProgress else {
            onStatusMessage?(L10n.tr("capture.saveInProgress"))
            return
        }
        session.selectionView.commitActiveTextIfNeeded()
        session.finish(reason: .pin)
    }

    func exportSelection(from session: CaptureSession, reason: CaptureSession.FinishReason) -> String? {
        guard let cropped = session.sdrCroppedImage(), let globalRect = session.selectionGlobalRect() else {
            return L10n.tr("common.cannotGenerateSelectionImageRetry")
        }
        let snapshot = session.makeExportSourceSnapshot(
            preferHDRHEIC: imageSaveService.savePreferencesStore.load().preferHDRHEIC
        )
        switch reason {
        case .copy:
            return exportCopy(session: session, sdrImage: cropped, pointSize: globalRect.size, snapshot: snapshot)
        case .pin:
            return exportPin(session: session, sdrImage: cropped, globalRect: globalRect, snapshot: snapshot)
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG, .scrollCapture, .recordScreen:
            return nil
        }
    }

    private func exportCopy(
        session: CaptureSession,
        sdrImage: CGImage,
        pointSize: CGSize,
        snapshot: CaptureExportSourceSnapshot?
    ) -> String? {
        if let snapshot, snapshot.hdrImage != nil, case .hdrPassthrough = snapshot.representation(
            destination: .inlineCopy,
            targetFormat: nil
        ) {
            let expectedChangeCount = pasteboardService.changeCount
            startHDRInlineCopy(snapshot: snapshot, expectedChangeCount: expectedChangeCount)
            return nil
        }
        if let snapshot {
            presentHDRDowngradeHintIfNeeded(
                session: session,
                snapshot: snapshot,
                destination: .inlineCopy,
                targetFormat: nil
            )
        }
        supersedePendingClipboardExportsForNewCopy()
        guard pasteboardService.writeImage(sdrImage, pointSize: pointSize) else {
            return L10n.tr("common.clipboardWriteFailed")
        }
        if let snapshot {
            triggerAutoSaveIfNeeded(source: snapshot)
        } else {
            triggerAutoSaveIfNeeded(sdrImage)
        }
        return nil
    }

    private func exportPin(
        session: CaptureSession,
        sdrImage: CGImage,
        globalRect: CGRect,
        snapshot: CaptureExportSourceSnapshot?
    ) -> String? {
        if let snapshot {
            presentHDRDowngradeHintIfNeeded(
                session: session,
                snapshot: snapshot,
                destination: .pin,
                targetFormat: nil
            )
        }
        let exportStyle = session.selectionView.activeExportStyle
        pinManager.addPin(
            image: sdrImage,
            frame: globalRect,
            hasBakedShadow: exportStyle.shadowEnabled,
            hasBakedCornerRadius: exportStyle.cornerRadius > 0
        )
        if let snapshot {
            triggerAutoSaveIfNeeded(source: snapshot)
        } else {
            triggerAutoSaveIfNeeded(sdrImage)
        }
        return nil
    }

    private func startHDRInlineCopy(
        snapshot: CaptureExportSourceSnapshot,
        expectedChangeCount: Int
    ) {
        supersedePendingClipboardExportsForNewCopy()
        let requestID = clipboardExportRequestID
        let service = pasteboardService
        let heicEncoder = hdrInlineHEICEncoder ?? { try ImageExportEncoder.encodeHDRHEIC($0) }
        inlineCopyTask = Task { [weak self] in
            let result = await service.writeHDRAndSDRImages(
                sdrImage: snapshot.sdrImage,
                expectedChangeCount: expectedChangeCount,
                heicEncoder: heicEncoder,
                shouldCommit: { [weak self] in
                    guard let self else { return false }
                    return clipboardExportRequestID == requestID
                },
                hdrImageProvider: {
                    try snapshot.render(destination: .inlineCopy, targetFormat: .heic).image
                }
            )
            guard let self, !Task.isCancelled, clipboardExportRequestID == requestID else { return }
            switch result {
            case .written:
                triggerAutoSaveIfNeeded(source: snapshot)
            case .encodeFailed, .writeFailed:
                onCaptureError?(L10n.tr("capture.hdr.copyFailed"))
            case .cancelled:
                break
            }
        }
    }

    func invalidateInlineCopyForNewExport() {
        clipboardExportRequestID &+= 1
        inlineCopyTask?.cancel()
        inlineCopyTask = nil
    }

    func supersedePendingClipboardExportsForNewCopy() {
        invalidateInlineCopyForNewExport()
        cancelPendingFileCopies()
    }

    func triggerAutoSaveIfNeeded(source: CaptureExportSourceSnapshot) {
        exportPostProcessor.autoSaveIfNeeded(source: source) { [weak self] result in
            self?.onStatusMessage?(ExportPostProcessor.statusMessage(for: result))
        }
    }

    func handleOCR(from session: CaptureSession) {
        guard activeSession === session, !session.isSaveInProgress, !session.isFinished else { return }
        session.selectionView.commitActiveTextIfNeeded()
        if session.selectionView.isEditingExactSize, !session.selectionView.commitExactSizeInput() {
            return
        }
        guard session.selectionView.hasValidSelection else {
            session.selectionView.showHint(L10n.tr("common.selectRegionFirst"))
            return
        }
        guard let cropped = session.sdrCroppedImage() else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }
        let regionCandidate = activeDisplayID.flatMap {
            makeLastRegionIfValid(session: session, displayID: $0)
        }
        let expectedLastRegionGeneration = lastRegionGeneration
        guard session.finish(reason: .ocrCopy) else { return }
        ocrCoordinator.run(image: cropped) { [weak self] outcome in
            guard let self else { return }
            handleDetachedOCROutcome(
                outcome,
                regionCandidate: regionCandidate,
                expectedLastRegionGeneration: expectedLastRegionGeneration
            )
        }
        onOCRProgressMessage?(L10n.tr("capture.ocr.progress"))
    }

    private func handleDetachedOCROutcome(
        _ outcome: OCRTaskOutcome,
        regionCandidate: LastCaptureRegion?,
        expectedLastRegionGeneration: UInt64
    ) {
        onOCRProgressDismissed?()
        switch outcome {
        case .copied:
            if let regionCandidate {
                updateLastRegion(regionCandidate, expectedGeneration: expectedLastRegionGeneration)
            }
            onStatusMessage?(L10n.tr("common.ocrCopied"))
        case .superseded:
            onStatusMessage?(L10n.tr("common.ocrSuperseded"))
        case .noTextFound:
            onStatusMessage?(L10n.tr("common.ocrNone"))
        case .clipboardWriteFailed:
            onCaptureError?(L10n.tr("common.clipboardWriteFailed"))
        case .failed:
            onCaptureError?(L10n.tr("capture.ocr.failed"))
        case .cancelled:
            break
        }
    }

    func cancelActiveSession() {
        captureRequestID &+= 1
        captureTask?.cancel()
        captureTask = nil
        let hadCaptureSave = savePNGTask != nil || activeSession?.isSaveInProgress == true
        savePNGRequestID &+= 1
        savePNGTask?.cancel()
        savePNGTask = nil
        quickSaveRequestID &+= 1
        quickSaveTask?.cancel()
        quickSaveTask = nil
        if hadCaptureSave {
            imageSaveService.cancelActiveSave()
        }
        invalidateInlineCopyForNewExport()
        barcodeRequestID &+= 1
        barcodeTask?.cancel()
        barcodeTask = nil
        isCapturingTransition = false
        scrollCaptureCoordinator.cancel()
        if let activeSession {
            activeSession.finish(reason: .cancel)
        } else {
            previousFrontmostApp = nil
        }
    }
}
