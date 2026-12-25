import AppKit

extension CaptureManager {
    /// 刷新上次选区：显示器断开或选区越界时提示并回退为普通截图。
    func recaptureLastRegion(action: LastRegionAction) {
        guard !hasActiveSession, !isCapturingTransition else { return }
        guard permissionService.isGranted else {
            onPermissionDenied?()
            return
        }
        guard let region = lastRegion else {
            onStatusMessage?("尚无历史选区，已开始普通截图")
            startCapture()
            return
        }
        guard let screen = NSScreen.screens.first(where: { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == region.displayID
        }) else {
            onStatusMessage?("上次显示器已断开，已切换为普通截图")
            startCapture()
            return
        }
        guard screen.frame.insetBy(dx: -1, dy: -1).contains(region.globalAppKitRect) else {
            onStatusMessage?("上次选区超出当前屏幕范围，已切换为普通截图")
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
                onCaptureError?("刷新截图失败，请确认屏幕录制权限后重试。")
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
            onCaptureError?("无法裁剪上次选区。")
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
                copyImageAsFileAsync(cropped, successMessage: "已刷新上次选区并复制文件")
            } else {
                let success = pasteboardService.writeImage(cropped, pointSize: region.globalAppKitRect.size)
                if success {
                    onStatusMessage?("已刷新上次选区并复制")
                } else {
                    onCaptureError?("写入剪贴板失败，请重试。")
                }
            }
        case .pin:
            pinManager.addPin(image: cropped, frame: region.globalAppKitRect)
            onStatusMessage?("已刷新上次选区并贴图")
        }
    }

    func handleBarcode(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        ocrTask?.cancel()
        ocrTask = nil
        ocrRequestID &+= 1
        session.selectionView.showHint("正在识别二维码 / 条形码…", duration: nil)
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
            onStatusMessage?(payloads.count > 1 ? "已识别 \(payloads.count) 个条码并复制" : "已识别并复制条码内容")
            if let webURL { onBarcodeWebURLDetected?(webURL) }
        } else {
            session.selectionView.showHint("写入剪贴板失败")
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
            session.selectionView.showHint("未识别到二维码 / 条形码，剪贴板未修改")
        } else {
            session.selectionView.showHint("条码识别失败，请重试")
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
                outcome.error = "无法启动滚动长截图，请重新框选后重试。"
            }
        case let .colorPick(hex):
            if pasteboardService.writeString(hex) {
                outcome.status = "已复制色值 \(hex)"
            } else {
                outcome.error = "复制色值失败，请重试。"
            }
        case .copy where isCopyAsFileEnabled:
            outcome.fileCopyImage = session.croppedImage()
            if outcome.fileCopyImage == nil {
                outcome.error = "无法生成选区图像，请重新框选后重试。"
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
            copyImageAsFileAsync(fileCopyImage, successMessage: "已复制截图文件")
        } else if let error = outcome.error {
            onCaptureError?(error)
        } else if let status = outcome.status {
            onStatusMessage?(status)
        }
    }

    /// 后台编码临时 PNG，完成后仅由最新且未遇到后续剪贴板变更的请求写剪贴板。
    func copyImageAsFileAsync(_ image: CGImage, successMessage: String) {
        fileCopyRequestID &+= 1
        let requestID = fileCopyRequestID
        let expectedChangeCount = pasteboardService.changeCount
        let writer: @MainActor (CGImage)
            async -> URL? = temporaryPNGWriter ?? {
                await self.pasteboardService.writeTemporaryPNGAsync($0)
            }
        let task = Task { [weak self, pasteboardService] in
            defer { self?.fileCopyTasks.removeValue(forKey: requestID) }
            let url = await writer(image)
            guard let self, !Task.isCancelled, requestID == fileCopyRequestID else {
                if let url { pasteboardService.tempFileStore.removeTemporaryPNG(at: url) }
                return
            }
            guard let url else {
                onCaptureError?("写入剪贴板失败，请重试。")
                return
            }
            switch pasteboardService.writeImageFileURLIfUnchanged(
                url,
                expectedChangeCount: expectedChangeCount
            ) {
            case .written:
                onStatusMessage?(successMessage)
            case .superseded:
                pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
                onStatusMessage?("剪贴板已有更新的内容，已放弃迟到的文件复制")
            case .failed:
                pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
                onCaptureError?("写入剪贴板失败，请重试。")
            }
        }
        fileCopyTasks[requestID] = task
    }

    func cancelPendingFileCopies() {
        fileCopyRequestID &+= 1
        for task in fileCopyTasks.values { task.cancel() }
        fileCopyTasks.removeAll()
    }

    func handleScrollCaptureRequest(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard session.selectionView.hasValidSelection else {
            session.selectionView.showHint("请先选择截图区域")
            return
        }
        if session.selectionView.annotations.isEmpty {
            session.finish(reason: .scrollCapture)
            return
        }
        session.selectionView.showInlineConfirmation(
            message: "长截图仅拼接原始画面，当前标注、马赛克与模糊不会带入",
            confirmTitle: "继续长截图",
            cancelTitle: "返回编辑",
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
        let tileFrame: CGRect
        let tileImage: CGImage
        let resolvedDisplayID: CGDirectDisplayID
        let tileLocalRect: CGRect
        let globalRect: CGRect
        if let layout = session.multiScreenLayout {
            globalRect = layout.globalRect(fromPrimaryLocal: localRect)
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
            globalRect = CoordinateConverter.globalAppKitRect(fromLocal: localRect, screenFrame: session.screenFrame)
        }
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: tileLocalRect,
            screenSize: tileFrame.size,
            imagePixelSize: CGSize(width: tileImage.width, height: tileImage.height)
        )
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
