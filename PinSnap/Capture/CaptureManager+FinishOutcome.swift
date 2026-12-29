import CoreGraphics

extension CaptureManager {
    struct FinishOutcome {
        var error: String?
        var status: String?
        var scrollRequest: ScrollCaptureRequest?
        var recordRequest: RecordScreenRequest?
        var fileCopyImage: CGImage?
        var fileCopySnapshot: CaptureExportSourceSnapshot?
    }

    func clearSessionCallbacks(_ session: CaptureSession) {
        session.onFinish = nil
        session.onRequestSavePNG = nil
        session.onRequestQuickSave = nil
        session.onRequestOCR = nil
        session.onRequestBarcode = nil
        session.onRequestScrollCapture = nil
    }

    func recordHistoryIfValid(session: CaptureSession) {
        guard let entry = session.makeHistoryEntry() else { return }
        historyStore.record(entry)
    }

    func clearHistory() {
        historyStore.clear()
    }

    func resolveFinishOutcome(session: CaptureSession, reason: CaptureSession.FinishReason) -> FinishOutcome {
        let displayID = activeDisplayID
        let outcome = resolveActionOutcome(session: session, reason: reason)
        switch reason {
        case .cancel, .colorPick:
            break
        case .ocrCopy:
            recordHistoryIfValid(session: session)
        case .copy, .pin, .barcodeCopy, .savePNG, .scrollCapture, .recordScreen:
            if reason != .scrollCapture, reason != .recordScreen {
                recordHistoryIfValid(session: session)
            }
            if let displayID { recordLastRegionIfValid(session: session, displayID: displayID) }
        }
        return outcome
    }

    private func resolveActionOutcome(
        session: CaptureSession,
        reason: CaptureSession.FinishReason
    ) -> FinishOutcome {
        var outcome = FinishOutcome()
        switch reason {
        case .cancel, .savePNG, .ocrCopy, .barcodeCopy:
            return outcome
        case .scrollCapture:
            outcome.scrollRequest = makeScrollCaptureRequest(from: session, displayID: activeDisplayID)
            if outcome.scrollRequest == nil {
                outcome.error = L10n.tr("capture.scroll.startFailed")
            }
        case .recordScreen:
            outcome.recordRequest = makeRecordScreenRequest(from: session, displayID: activeDisplayID)
            if outcome.recordRequest == nil {
                outcome.error = L10n.tr("capture.error.noScreen")
            }
        case let .colorPick(hex):
            invalidateInlineCopyForNewExport()
            if pasteboardService.writeString(hex) {
                outcome.status = L10n.format("capture.color.copied", hex)
            } else {
                outcome.error = L10n.tr("capture.color.copyFailed")
            }
        case .copy where isCopyAsFileEnabled:
            let snapshot = session.makeExportSourceSnapshot(
                preferHDRHEIC: imageSaveService.savePreferencesStore.load().preferHDRHEIC
            )
            outcome.fileCopySnapshot = snapshot
            outcome.fileCopyImage = snapshot?.sdrImage ?? session.sdrCroppedImage()
            if outcome.fileCopyImage == nil {
                outcome.error = L10n.tr("common.cannotGenerateSelectionImageRetry")
            }
        case .copy, .pin:
            outcome.error = exportSelection(from: session, reason: reason)
        }
        return outcome
    }

    func deliverFinishOutcome(_ outcome: FinishOutcome) {
        if let request = outcome.recordRequest {
            if isRecordingActiveProvider?() == true {
                notifyRecordingActiveCaptureBlocked()
            } else {
                onRecordScreenRequest?(request)
            }
        } else if let request = outcome.scrollRequest {
            scrollCaptureCoordinator.start(request: request, copyAsFileEnabled: isCopyAsFileEnabled)
        } else if let fileCopySnapshot = outcome.fileCopySnapshot {
            copyImageAsFileAsync(
                snapshot: fileCopySnapshot,
                successMessage: L10n.tr("capture.fileCopy.copied")
            )
        } else if let fileCopyImage = outcome.fileCopyImage {
            copyImageAsFileAsync(fileCopyImage, successMessage: L10n.tr("capture.fileCopy.copied"))
        } else if let error = outcome.error {
            onCaptureError?(error)
        } else if let status = outcome.status {
            onStatusMessage?(status)
        }
    }

    /// Encodes a temporary PNG in the background; only the latest request that has not seen a subsequent pasteboard
    /// change writes to the pasteboard.
    func copyImageAsFileAsync(_ image: CGImage, successMessage: String) {
        supersedePendingClipboardExportsForNewCopy()
        let expectedChangeCount = pasteboardService.changeCount
        fileCopyRequestID &+= 1
        let requestID = fileCopyRequestID
        let copyService = fileCopyService
        let task = Task { [weak self, copyService] in
            defer { self?.fileCopyTasks.removeValue(forKey: requestID) }
            let outcome = await copyService.copyAsFile(
                image,
                expectedChangeCount: expectedChangeCount,
                shouldCommit: { [weak self] in
                    guard let self else { return false }
                    return fileCopyRequestID == requestID
                }
            )
            guard let self, !Task.isCancelled, fileCopyRequestID == requestID else { return }
            handleFileCopyOutcome(outcome, successMessage: successMessage) {
                self.triggerAutoSaveIfNeeded(image)
            }
        }
        fileCopyTasks[requestID] = task
    }

    /// Renders HDR HEIC crop (or SDR fallback) off the main thread, writes a format-matching temporary file, and
    /// runs independent auto-save policy after a successful write.
    func copyImageAsFileAsync(snapshot: CaptureExportSourceSnapshot, successMessage: String) {
        supersedePendingClipboardExportsForNewCopy()
        let expectedChangeCount = pasteboardService.changeCount
        presentHDRDowngradeHintIfNeeded(
            session: nil,
            snapshot: snapshot,
            destination: .fileCopy,
            targetFormat: nil
        )
        fileCopyRequestID &+= 1
        let requestID = fileCopyRequestID
        let copyService = fileCopyService
        let task = Task { [weak self, copyService] in
            defer { self?.fileCopyTasks.removeValue(forKey: requestID) }
            guard let self else { return }
            do {
                let representation = snapshot.representation(destination: .fileCopy, targetFormat: nil)
                let renderFormat: ImageExportFormat = if case .hdrPassthrough = representation { .heic } else { .png }
                let rendered = try await renderSnapshotForFileCopy(snapshot: snapshot, format: renderFormat)
                guard !Task.isCancelled, fileCopyRequestID == requestID else { return }
                let outcome = await copyService.copyAsFile(
                    rendered.image,
                    format: rendered.format,
                    expectedChangeCount: expectedChangeCount,
                    shouldCommit: { [weak self] in
                        guard let self else { return false }
                        return fileCopyRequestID == requestID
                    }
                )
                guard !Task.isCancelled, fileCopyRequestID == requestID else { return }
                handleFileCopyOutcome(outcome, successMessage: successMessage) {
                    self.triggerAutoSaveIfNeeded(source: snapshot)
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled, fileCopyRequestID == requestID {
                    onCaptureError?(L10n.tr("capture.hdr.copyFailed"))
                }
            }
        }
        fileCopyTasks[requestID] = task
    }

    private func renderSnapshotForFileCopy(
        snapshot: CaptureExportSourceSnapshot,
        format: ImageExportFormat
    ) async throws -> RenderedExportImage {
        let customRenderer = fileCopySnapshotRenderer
        let renderTask = Task.detached(priority: .userInitiated) {
            if let customRenderer { return try customRenderer(snapshot, format) }
            return try snapshot.render(destination: .fileCopy, targetFormat: format)
        }
        return try await withTaskCancellationHandler {
            try await renderTask.value
        } onCancel: {
            renderTask.cancel()
        }
    }

    private func handleFileCopyOutcome(
        _ outcome: FileCopyOutcome,
        successMessage: String,
        onWritten: () -> Void
    ) {
        switch outcome {
        case .written:
            onStatusMessage?(successMessage)
            onWritten()
        case .superseded:
            onStatusMessage?(L10n.tr("capture.fileCopy.superseded"))
        case .encodeFailed, .writeFailed:
            onCaptureError?(L10n.tr("common.clipboardWriteFailed"))
        case .cancelled:
            break
        }
    }

    func cancelPendingFileCopies() {
        fileCopyRequestID &+= 1
        fileCopyService.cancelAll()
        for task in fileCopyTasks.values { task.cancel() }
        fileCopyTasks.removeAll()
    }

    func triggerAutoSaveIfNeeded(_ image: CGImage) {
        exportPostProcessor.autoSaveIfNeeded(image) { [weak self] result in
            self?.onStatusMessage?(ExportPostProcessor.statusMessage(for: result))
        }
    }
}
