import AppKit

extension CaptureManager {
    func handleSavePNG(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        // 保存面板默认层级低于 .screenSaver，弹出前临时隐藏全部遮罩，防止弹窗被遮挡假死。
        guard !session.isSaveInProgress else { return }
        let previousLevels = session.overlayWindows.map(\.level)
        ocrRequestID &+= 1
        ocrTask?.cancel()
        ocrTask = nil
        barcodeRequestID &+= 1
        barcodeTask?.cancel()
        barcodeTask = nil
        session.isSaveInProgress = true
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
            session.selectionView.showHint("无法生成选区图像")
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
                    onStatusMessage?("已保存 \(url.lastPathComponent)")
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
            onStatusMessage?("正在保存图像，请完成或取消后再贴图")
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
            triggerAutoSaveIfNeeded(cropped)
        case .pin:
            let hasBakedShadow = session.selectionView.activeExportStyle.shadowEnabled
            pinManager.addPin(image: cropped, frame: globalRect, hasBakedShadow: hasBakedShadow)
            triggerAutoSaveIfNeeded(cropped)
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG, .scrollCapture:
            break
        }
        return nil
    }

    private func triggerAutoSaveIfNeeded(_ image: CGImage) {
        let skip = NSEvent.modifierFlags.contains(.option)
        guard !skip, imageSaveService.savePreferencesStore.load().autoSaveEnabled else { return }
        Task { [weak self, imageSaveService] in
            guard let result = await imageSaveService.autoSaveIfEnabledAsync(image, skip: skip),
                  let self else { return }
            switch result {
            case let .saved(url):
                onStatusMessage?("已自动保存 \(url.lastPathComponent)")
            case let .needsDirectorySelection(message), let .failed(message):
                onStatusMessage?(message)
            }
        }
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
