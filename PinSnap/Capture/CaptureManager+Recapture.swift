import AppKit

extension CaptureManager {
    /// 刷新上次选区：显示器断开或选区越界时提示并回退为普通截图。
    func recaptureLastRegion(action: LastRegionAction) {
        guard activeSession == nil, !isCapturingTransition else { return }
        guard permissionService.isGranted else {
            permissionService.requestAccess()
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
                let image = try await PerformanceSignpost.measureAsync("RecaptureRegion") {
                    try await screenCaptureService.captureFullScreen(
                        displayID: region.displayID,
                        pixelSize: pixelSize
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
        switch action {
        case .copy:
            let success = isCopyAsFileEnabled
                ? pasteboardService.writeImageAsFileURL(cropped)
                : pasteboardService.writeImage(cropped, pointSize: region.globalAppKitRect.size)
            if success {
                onStatusMessage?(isCopyAsFileEnabled ? "已刷新上次选区并复制文件" : "已刷新上次选区并复制")
            } else {
                onCaptureError?("写入剪贴板失败，请重试。")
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
        barcodeTask = Task { [weak self, barcodeService] in
            guard let self else { return }
            defer {
                if self.barcodeRequestID == requestID {
                    self.barcodeTask = nil
                }
            }
            do {
                let payloads = try await barcodeService.detectBarcodes(in: cropped)
                handleBarcodeSuccess(payloads, requestID: requestID, session: session)
            } catch is CancellationError {
                return
            } catch {
                handleBarcodeError(error, requestID: requestID, session: session)
            }
        }
    }

    private func handleBarcodeSuccess(_ payloads: [String], requestID: UInt64, session: CaptureSession) {
        guard !Task.isCancelled, barcodeRequestID == requestID, activeSession === session else { return }
        let merged = BarcodeService.formatClipboardText(from: payloads)
        if pasteboardService.writeString(merged) {
            let webURL = BarcodeService.webURL(from: payloads)
            session.finish(reason: .barcodeCopy)
            onStatusMessage?(payloads.count > 1 ? "已识别 \(payloads.count) 个条码并复制" : "已识别并复制条码内容")
            if let webURL { onBarcodeWebURLDetected?(webURL) }
        } else {
            session.selectionView.showHint("写入剪贴板失败")
        }
    }

    private func handleBarcodeError(_ error: Error, requestID: UInt64, session: CaptureSession) {
        guard !Task.isCancelled, barcodeRequestID == requestID, activeSession === session else { return }
        if case BarcodeError.noBarcodeFound = error {
            session.selectionView.showHint("未识别到二维码 / 条形码，剪贴板未修改")
        } else {
            session.selectionView.showHint("条码识别失败，请重试")
        }
    }
}
