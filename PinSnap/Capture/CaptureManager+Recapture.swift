import AppKit

extension CaptureManager {
    /// Refreshes the last selection: prompts and falls back to a normal capture when a display disconnects or the
    /// selection is out of bounds.
    func recaptureLastRegion(action: LastRegionAction) {
        guard !hasActiveSession, !isCapturingTransition else { return }
        guard permissionService.isGranted else {
            onPermissionDenied?()
            return
        }
        guard let region = lastRegion else {
            onStatusMessage?(L10n.tr("capture.recapture.noRegion"))
            startCapture()
            return
        }
        guard let screen = NSScreen.screens.first(where: { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == region.displayID
        }) else {
            onStatusMessage?(L10n.tr("capture.recapture.screenDisconnected"))
            startCapture()
            return
        }
        guard screen.frame.insetBy(dx: -1, dy: -1).contains(region.globalAppKitRect) else {
            onStatusMessage?(L10n.tr("capture.recapture.outOfBounds"))
            startCapture()
            return
        }
        executeRecapture(region: region, screenFrame: screen.frame, scale: screen.backingScaleFactor, action: action)
    }

    private func executeRecapture(
        region: LastCaptureRegion,
        screenFrame: CGRect,
        scale: CGFloat,
        action: LastRegionAction
    ) {
        let pixelSize = CGSize(width: screenFrame.width * scale, height: screenFrame.height * scale)
        isCapturingTransition = true
        captureRequestID &+= 1
        let requestID = captureRequestID
        captureTask = Task { [weak self, screenCaptureService] in
            guard let self else { return }
            defer {
                if self.captureRequestID == requestID {
                    self.isCapturingTransition = false
                    self.captureTask = nil
                }
            }
            do {
                let excludedNumbers = (extraExcludedWindowNumbersProvider?() ?? []).filter { $0 > 0 }
                let image = try await PerformanceSignpost.measureAsync("RecaptureRegion") {
                    try await screenCaptureService.captureFullScreen(
                        displayID: region.displayID,
                        pixelSize: pixelSize,
                        excludingWindowNumbers: excludedNumbers
                    )
                }
                guard !Task.isCancelled, captureRequestID == requestID else { return }
                deliverRecapturedImage(image, region: region, screenFrame: screenFrame, action: action)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, captureRequestID == requestID else { return }
                onCaptureError?(L10n.tr("capture.recapture.failed"))
            }
        }
    }

    private func deliverRecapturedImage(
        _ image: CGImage,
        region: LastCaptureRegion,
        screenFrame: CGRect,
        action: LastRegionAction
    ) {
        let localRect = CGRect(
            x: region.globalAppKitRect.minX - screenFrame.minX,
            y: region.globalAppKitRect.minY - screenFrame.minY,
            width: region.globalAppKitRect.width,
            height: region.globalAppKitRect.height
        )
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localRect,
            screenSize: screenFrame.size,
            imagePixelSize: CGSize(width: image.width, height: image.height)
        )
        guard let cropped = RenderEngine.renderCrop(image: image, pixelRect: pixelRect) else {
            onCaptureError?(L10n.tr("capture.recapture.cropFailed"))
            return
        }
        historyStore.record(CaptureHistoryEntry(
            croppedBaseImage: cropped,
            localSelectionRect: localRect,
            globalSelectionRect: region.globalAppKitRect
        ))
        switch action {
        case .copy:
            if isCopyAsFileEnabled {
                copyImageAsFileAsync(cropped, successMessage: L10n.tr("capture.recapture.copiedFile"))
            } else {
                let success = pasteboardService.writeImage(cropped, pointSize: region.globalAppKitRect.size)
                if success {
                    onStatusMessage?(L10n.tr("capture.recapture.copied"))
                    triggerAutoSaveIfNeeded(cropped)
                } else {
                    onCaptureError?(L10n.tr("common.clipboardWriteFailed"))
                }
            }
        case .pin:
            pinManager.addPin(image: cropped, frame: region.globalAppKitRect)
            onStatusMessage?(L10n.tr("capture.recapture.pinned"))
            triggerAutoSaveIfNeeded(cropped)
        }
    }

    func handleBarcode(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint(L10n.tr("common.cannotGenerateSelectionImage"))
            return
        }
        ocrTask?.cancel()
        ocrTask = nil
        ocrRequestID &+= 1
        session.selectionView.showHint(L10n.tr("capture.barcode.progress"), duration: nil)
        barcodeTask?.cancel()
        barcodeRequestID &+= 1
        let requestID = barcodeRequestID
        barcodeTask = Task { [weak self, weak session, barcodeService] in
            guard let self else { return }
            defer {
                if self.barcodeRequestID == requestID {
                    self.barcodeTask = nil
                }
            }
            do {
                let payloads = try await barcodeService.detectBarcodes(in: cropped)
                guard let session else { return }
                handleBarcodeSuccess(payloads, requestID: requestID, session: session)
            } catch is CancellationError {
                return
            } catch {
                guard let session else { return }
                handleBarcodeError(error, requestID: requestID, session: session)
            }
        }
    }

    private func handleBarcodeSuccess(_ payloads: [String], requestID: UInt64, session: CaptureSession) {
        guard !Task.isCancelled,
              barcodeRequestID == requestID,
              activeSession === session,
              !session.isSaveInProgress,
              !session.isFinished
        else { return }
        let merged = BarcodeService.formatClipboardText(from: payloads)
        if pasteboardService.writeString(merged) {
            let webURL = BarcodeService.webURL(from: payloads)
            guard session.finish(reason: .barcodeCopy) else { return }
            onStatusMessage?(
                payloads.count > 1 ? L10n.format("common.barcodeMultiple", payloads.count) : L10n
                    .tr("common.barcodeSingle")
            )
            if let webURL { onBarcodeWebURLDetected?(webURL) }
        } else {
            session.selectionView.showHint(L10n.tr("common.clipboardWriteFailedShort"))
        }
    }

    private func handleBarcodeError(_ error: Error, requestID: UInt64, session: CaptureSession) {
        guard !Task.isCancelled,
              barcodeRequestID == requestID,
              activeSession === session,
              !session.isSaveInProgress,
              !session.isFinished
        else { return }
        if case BarcodeError.noBarcodeFound = error {
            session.selectionView.showHint(L10n.tr("common.barcodeNone"))
        } else {
            session.selectionView.showHint(L10n.tr("capture.barcode.failed"))
        }
    }

    struct FinishOutcome {
        var error: String?
        var status: String?
        var scrollRequest: ScrollCaptureRequest?
        var fileCopyImage: CGImage?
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
        case .copy, .pin, .ocrCopy, .barcodeCopy, .savePNG, .scrollCapture:
            if reason != .scrollCapture {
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
        case let .colorPick(hex):
            if pasteboardService.writeString(hex) {
                outcome.status = L10n.format("capture.color.copied", hex)
            } else {
                outcome.error = L10n.tr("capture.color.copyFailed")
            }
        case .copy where isCopyAsFileEnabled:
            outcome.fileCopyImage = session.croppedImage()
            if outcome.fileCopyImage == nil {
                outcome.error = L10n.tr("common.cannotGenerateSelectionImageRetry")
            }
        case .copy, .pin:
            outcome.error = exportSelection(from: session, reason: reason)
        }
        return outcome
    }

    func deliverFinishOutcome(_ outcome: FinishOutcome) {
        if let request = outcome.scrollRequest {
            scrollCaptureCoordinator.start(request: request, copyAsFileEnabled: isCopyAsFileEnabled)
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
        fileCopyRequestID &+= 1
        let requestID = fileCopyRequestID
        let copyService = fileCopyService
        let task = Task { [weak self, copyService] in
            defer { self?.fileCopyTasks.removeValue(forKey: requestID) }
            let outcome = await copyService.copyAsFile(image)
            guard let self else { return }
            switch outcome {
            case .written:
                onStatusMessage?(successMessage)
                triggerAutoSaveIfNeeded(image)
            case .superseded:
                onStatusMessage?(L10n.tr("capture.fileCopy.superseded"))
            case .encodeFailed, .writeFailed:
                onCaptureError?(L10n.tr("common.clipboardWriteFailed"))
            case .cancelled:
                break
            }
        }
        fileCopyTasks[requestID] = task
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

    func handleScrollCaptureRequest(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard session.selectionView.hasValidSelection else {
            session.selectionView.showHint(L10n.tr("common.selectRegionFirst"))
            return
        }
        if session.selectionView.annotations.isEmpty {
            session.finish(reason: .scrollCapture)
            return
        }
        session.selectionView.showInlineConfirmation(
            message: L10n.tr("capture.scroll.discardAnnotations"),
            confirmTitle: L10n.tr("capture.scroll.confirm"),
            cancelTitle: L10n.tr("capture.scroll.cancel"),
            onConfirm: { [weak self, weak session] in
                guard let self, let session, activeSession === session, !session.isFinished else { return }
                session.finish(reason: .scrollCapture)
            },
            onCancel: {}
        )
    }

    func makeScrollCaptureRequest(
        from session: CaptureSession,
        displayID: CGDirectDisplayID?
    ) -> ScrollCaptureRequest? {
        guard let localRect = session.selectionView.selectionRect,
              session.selectionView.hasValidSelection
        else { return nil }
        let context = session.coordinateContext
        let tileFrame: CGRect
        let tileImage: CGImage
        let resolvedDisplayID: CGDirectDisplayID
        let tileLocalRect: CGRect
        let globalRect = context.globalRect(fromPrimaryLocal: localRect)
        if let layout = context.multiScreenLayout {
            guard let tile = layout.singleContainingTile(forGlobalRect: globalRect) else { return nil }
            tileFrame = tile.frame
            tileImage = tile.image
            resolvedDisplayID = tile.displayID
            tileLocalRect = CoordinateConverter.localAppKitRect(fromGlobal: globalRect, screenFrame: tile.frame)
        } else {
            guard let displayID else { return nil }
            tileFrame = session.screenFrame
            tileImage = session.image
            resolvedDisplayID = displayID
            tileLocalRect = localRect
        }
        let tileContext = SelectionCoordinateContext(
            screenFrame: tileFrame,
            imagePixelSize: CGSize(width: tileImage.width, height: tileImage.height)
        )
        let pixelRect = tileContext.pixelCropRect(for: tileLocalRect)
        guard let initialCrop = RenderEngine.renderCrop(image: tileImage, pixelRect: pixelRect) else {
            return nil
        }
        let matchingScreen = NSScreen.screens.first(where: { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == resolvedDisplayID
        })
        let visibleFrame = matchingScreen?.visibleFrame ?? tileFrame
        let screenScale = tileFrame.width > 0
            ? CGFloat(tileImage.width) / tileFrame.width
            : (matchingScreen?.backingScaleFactor ?? 1)
        return ScrollCaptureRequest(
            displayID: resolvedDisplayID,
            screenFrame: tileFrame,
            visibleFrame: visibleFrame,
            screenScale: screenScale,
            screenPixelSize: CGSize(width: tileImage.width, height: tileImage.height),
            localSelectionRect: tileLocalRect,
            globalSelectionRect: globalRect,
            initialCroppedImage: initialCrop,
            exportStyle: session.selectionView.activeExportStyle
        )
    }
}
