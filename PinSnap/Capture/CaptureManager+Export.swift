import AppKit

extension CaptureManager {
    func handleSavePNG(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }
        // The save panel sits below .screenSaver by default, so temporarily hide all overlays before presenting it to
        // avoid a blocked, unresponsive dialog.
        guard !session.isSaveInProgress else { return }
        let previousLevels = session.overlayWindows.map(\.level)
        ocrRequestID &+= 1
        ocrTask?.cancel()
        ocrTask = nil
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
        let saveAction: @MainActor (CGImage) async -> ImageSaveResult = savePNGHandler ?? {
            await self.imageSaveService.saveImageWithPanelAsync($0)
        }
        savePNGTask = Task { [weak self, weak session] in
            defer {
                if let self, self.savePNGRequestID == requestID {
                    self.savePNGTask = nil
                }
            }
            let result = await saveAction(cropped)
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
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }
        guard !session.isSaveInProgress else { return }
        session.isSaveInProgress = true
        quickSaveRequestID &+= 1
        let requestID = quickSaveRequestID
        quickSaveTask?.cancel()
        let action: @MainActor (CGImage) async -> QuickSaveResult = quickSaveHandler ?? {
            await self.imageSaveService.quickSaveAsync($0)
        }
        quickSaveTask = Task { [weak self, weak session] in
            defer {
                if let self, self.quickSaveRequestID == requestID {
                    self.quickSaveTask = nil
                }
            }
            let result = await action(cropped)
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
        guard let cropped = session.croppedImage(), let globalRect = session.selectionGlobalRect() else {
            return L10n.tr("common.cannotGenerateSelectionImageRetry")
        }
        switch reason {
        case .copy:
            // "Copy as file" uses the background encoding path in resolveFinishOutcome; here we only handle in-memory
            // image copying.
            let success = pasteboardService.writeImage(cropped, pointSize: globalRect.size)
            if !success {
                return L10n.tr("common.clipboardWriteFailed")
            }
            triggerAutoSaveIfNeeded(cropped)
        case .pin:
            let exportStyle = session.selectionView.activeExportStyle
            let hasBakedShadow = exportStyle.shadowEnabled
            let hasBakedCornerRadius = exportStyle.cornerRadius > 0
            pinManager.addPin(
                image: cropped,
                frame: globalRect,
                hasBakedShadow: hasBakedShadow,
                hasBakedCornerRadius: hasBakedCornerRadius
            )
            triggerAutoSaveIfNeeded(cropped)
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG, .scrollCapture:
            break
        }
        return nil
    }

    // The auto-save entry point is forwarded to ExportPostProcessor via CaptureManager.triggerAutoSaveIfNeeded.

    func handleOCR(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard session.selectionView.hasValidSelection else {
            session.selectionView.showHint(L10n.tr("common.selectRegionFirst"))
            return
        }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }
        barcodeTask?.cancel()
        barcodeTask = nil
        barcodeRequestID &+= 1
        session.selectionView.showHint(L10n.tr("capture.ocr.progress"), duration: nil)
        ocrTask?.cancel()
        ocrRequestID &+= 1
        let requestID = ocrRequestID
        ocrTask = Task { [weak self, weak session, ocrService] in
            guard let self else { return }
            defer {
                if self.ocrRequestID == requestID {
                    self.ocrTask = nil
                }
            }
            do {
                let text = try await ocrService.recognizeText(in: cropped)
                guard let session else { return }
                handleOCRSuccess(text, requestID: requestID, session: session)
            } catch is CancellationError {
                return
            } catch {
                guard let session else { return }
                handleOCRError(error, requestID: requestID, session: session)
            }
        }
    }

    private func handleOCRSuccess(_ text: String, requestID: UInt64, session: CaptureSession) {
        guard isCurrentOCRRequest(requestID: requestID, session: session),
              !session.isSaveInProgress,
              !session.isFinished
        else { return }
        if pasteboardService.writeString(text) {
            guard session.finish(reason: .ocrCopy) else { return }
            onStatusMessage?(L10n.tr("common.ocrCopied"))
        } else {
            session.selectionView.showHint(L10n.tr("common.clipboardWriteFailedShort"))
        }
    }

    private func handleOCRError(_ error: Error, requestID: UInt64, session: CaptureSession) {
        guard isCurrentOCRRequest(requestID: requestID, session: session),
              !session.isSaveInProgress,
              !session.isFinished
        else { return }
        if case OCRError.noTextFound = error {
            session.selectionView.showHint(L10n.tr("common.ocrNone"))
        } else {
            session.selectionView.showHint(L10n.tr("capture.ocr.failed"))
        }
    }

    private func isCurrentOCRRequest(requestID: UInt64, session: CaptureSession) -> Bool {
        !Task.isCancelled && ocrRequestID == requestID && activeSession === session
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
        ocrRequestID &+= 1
        ocrTask?.cancel()
        ocrTask = nil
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
