import AppKit

extension CaptureManager {
    func handleSavePNG(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        // 保存面板默认层级低于 .screenSaver，弹出前临时隐藏遮罩，防止弹窗被遮挡假死。
        let previousLevel = session.overlayWindow.level
        guard !session.isSaveInProgress else { return }
        ocrRequestID &+= 1
        ocrTask?.cancel()
        ocrTask = nil
        barcodeRequestID &+= 1
        barcodeTask?.cancel()
        barcodeTask = nil
        session.isSaveInProgress = true
        session.overlayWindow.level = .normal
        session.overlayWindow.orderOut(nil)
        savePNGTask?.cancel()
        savePNGRequestID &+= 1
        let requestID = savePNGRequestID
        let saveAction: @MainActor (CGImage) async -> ImageSaveResult = savePNGHandler ?? {
            await self.imageSaveService.savePNGAsync($0)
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
                restoreOverlay(session, level: previousLevel)
            case let .failed(message):
                session.selectionView.showHint(message)
                restoreOverlay(session, level: previousLevel)
            }
        }
    }

    private func restoreOverlay(_ session: CaptureSession, level: NSWindow.Level) {
        session.overlayWindow.level = level
        session.overlayWindow.makeKeyAndOrderFront(nil)
        session.overlayWindow.makeFirstResponder(session.selectionView)
    }

    func pinCurrentSelection() {
        guard let session = activeSession else { return }
        guard !session.isSaveInProgress else {
            onStatusMessage?("正在保存 PNG，请完成或取消后再贴图")
            return
        }
        session.selectionView.commitActiveTextIfNeeded()
        session.finish(reason: .pin)
    }

    func exportSelection(from session: CaptureSession, reason: CaptureSession.FinishReason) -> String? {
        guard let cropped = session.croppedImage(), let globalRect = session.selectionGlobalRect() else {
            return "无法生成选区图像，请重新框选后重试。"
        }
        switch reason {
        case .copy:
            // “复制为文件”走 resolveFinishOutcome 中的后台编码路径，这里只处理内存图像复制。
            let success = pasteboardService.writeImage(cropped, pointSize: globalRect.size)
            if !success {
                return "写入剪贴板失败，请重试。"
            }
        case .pin:
            let hasBakedShadow = session.selectionView.activeExportStyle.shadowEnabled
            pinManager.addPin(image: cropped, frame: globalRect, hasBakedShadow: hasBakedShadow)
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG, .scrollCapture:
            break
        }
        return nil
    }

    func handleOCR(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard session.selectionView.hasValidSelection else {
            session.selectionView.showHint("请先选择截图区域")
            return
        }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        barcodeTask?.cancel()
        barcodeTask = nil
        barcodeRequestID &+= 1
        session.selectionView.showHint("正在识别文字…", duration: nil)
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
            onStatusMessage?("已识别并复制文字")
        } else {
            session.selectionView.showHint("写入剪贴板失败")
        }
    }

    private func handleOCRError(_ error: Error, requestID: UInt64, session: CaptureSession) {
        guard isCurrentOCRRequest(requestID: requestID, session: session),
              !session.isSaveInProgress,
              !session.isFinished
        else { return }
        if case OCRError.noTextFound = error {
            session.selectionView.showHint("未识别到文字，剪贴板未修改")
        } else {
            session.selectionView.showHint("文字识别失败，请重试")
        }
    }

    private func isCurrentOCRRequest(requestID: UInt64, session: CaptureSession) -> Bool {
        !Task.isCancelled && ocrRequestID == requestID && activeSession === session
    }
}
