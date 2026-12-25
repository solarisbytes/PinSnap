import AppKit

extension AppDelegate {
    private func canOpenCodeCard() -> Bool {
        !captureManager.hasActiveSession
            && !captureManager.isCapturingTransition
            && !captureManager.scrollCaptureCoordinator.isActive
    }

    func openCodeCardFromClipboardOrBlank() {
        guard canOpenCodeCard() else {
            statusBarController?.showTransientStatusTooltip("已有截图进行中，请先完成或取消")
            return
        }
        delayedCaptureController.cancel()

        if let existing = codeCardWindowController, existing.window?.isVisible == true {
            let currentChangeCount = pasteboardService.changeCount
            let clip = pasteboardService.readPlainTextForCodeCard()
            let keepExisting = existing.hasUserEdits
                && (clip.text == nil || currentChangeCount == existing.lastLoadedClipboardChangeCount)
            if keepExisting {
                existing.showWindowAndActivate(code: nil, title: nil, language: nil)
                return
            }
            if let text = clip.text {
                existing.lastLoadedClipboardChangeCount = currentChangeCount
                existing.showWindowAndActivate(code: text, title: "", language: nil)
                return
            }
            if let errorMessage = clip.errorMessage {
                statusBarController?.showTransientStatusTooltip(errorMessage)
            }
            existing.showWindowAndActivate(code: nil, title: nil, language: nil)
            return
        }

        let currentChangeCount = pasteboardService.changeCount
        let clip = pasteboardService.readPlainTextForCodeCard()
        if let text = clip.text {
            let controller = ensureCodeCardWindowController()
            controller.lastLoadedClipboardChangeCount = currentChangeCount
            controller.showWindowAndActivate(code: text, title: "", language: nil)
            return
        }
        if let errorMessage = clip.errorMessage {
            statusBarController?.showTransientStatusTooltip(errorMessage)
        }
        openCodeCard(initialCode: nil, title: nil, language: nil)
    }

    func openCodeCard(initialCode: String?, title: String?, language: CodeLanguage?) {
        guard canOpenCodeCard() else {
            statusBarController?.showTransientStatusTooltip("已有截图进行中，请先完成或取消")
            return
        }
        delayedCaptureController.cancel()
        let controller = ensureCodeCardWindowController()
        controller.showWindowAndActivate(code: initialCode, title: title, language: language)
    }

    @discardableResult
    func openCodeCard(fromFileURL url: URL) async -> Bool {
        guard canOpenCodeCard() else {
            statusBarController?.showTransientStatusTooltip("已有截图进行中，请先完成或取消")
            return false
        }
        delayedCaptureController.cancel()
        let result = await Task.detached(priority: .userInitiated) {
            CodeCardFileLoader.loadSourceFile(at: url)
        }.value
        switch result {
        case let .success(loaded):
            openCodeCard(initialCode: loaded.code, title: loaded.filename, language: loaded.detectedLanguage)
            return true
        case let .failure(error):
            logger.info("拒绝载入源码文件: code=\(String(describing: error), privacy: .public)")
            statusBarController?.showTransientStatusTooltip(error.userMessage)
            return false
        }
    }

    func cancelPendingCodeCardFileCopy() {
        codeCardCopyRequestID &+= 1
        codeCardCopyTask?.cancel()
        codeCardCopyTask = nil
    }

    private func ensureCodeCardWindowController() -> CodeCardWindowController {
        if let existing = codeCardWindowController {
            return existing
        }
        let controller = CodeCardWindowController(preferencesStore: codeCardPreferencesStore)
        controller.onCopyImage = { [weak self] image, pointSize in
            self?.copyCodeCardImage(image, pointSize: pointSize)
        }
        controller.onSaveImage = { [weak self, imageSaveService] image in
            Task { [weak self] in
                let result = await imageSaveService.saveImageWithPanelAsync(image)
                if case let .failed(message) = result {
                    self?.showAlert(title: "保存失败", message: message)
                }
            }
        }
        controller.onQuickSaveImage = { [weak self] image in
            self?.performQuickSaveFromPin(image)
        }
        controller.onPinImage = { [weak self] image, pointSize, hasBakedShadow in
            self?.pinCodeCardImage(image, pointSize: pointSize, hasBakedShadow: hasBakedShadow)
        }
        controller.onDropFileURLs = { [weak self] urls in
            guard let first = urls.first else { return }
            Task { [weak self] in _ = await self?.openCodeCard(fromFileURL: first) }
        }
        controller.onClose = { [weak self] in
            self?.codeCardWindowController = nil
        }
        codeCardWindowController = controller
        return controller
    }

    private func copyCodeCardImage(_ image: CGImage, pointSize: CGSize) {
        if captureManager.isCopyAsFileEnabled {
            copyCodeCardImageAsFile(image)
            return
        }
        if pasteboardService.writeImage(image, pointSize: pointSize) {
            statusBarController?.showTransientStatusTooltip(
                L10n.tr("codeCard.copied", fallback: "已复制代码卡片图像")
            )
        } else {
            showAlert(title: "复制失败", message: "写入剪贴板失败，请重试。")
        }
    }

    private func copyCodeCardImageAsFile(_ image: CGImage) {
        let expectedChangeCount = pasteboardService.changeCount
        codeCardCopyTask?.cancel()
        codeCardCopyRequestID &+= 1
        let requestID = codeCardCopyRequestID
        codeCardCopyTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.codeCardCopyRequestID == requestID {
                    self.codeCardCopyTask = nil
                }
            }
            guard let url = await pasteboardService.writeTemporaryPNGAsync(image) else {
                if !Task.isCancelled, codeCardCopyRequestID == requestID {
                    showAlert(title: "复制失败", message: "写入临时图像文件失败，请重试。")
                }
                return
            }
            guard !Task.isCancelled,
                  codeCardCopyRequestID == requestID,
                  captureManager.isCopyAsFileEnabled
            else {
                pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
                return
            }
            handleCodeCardFileCopyResult(
                pasteboardService.writeImageFileURLIfUnchanged(url, expectedChangeCount: expectedChangeCount),
                url: url
            )
        }
    }

    private func handleCodeCardFileCopyResult(_ result: PasteboardFileWriteResult, url: URL) {
        switch result {
        case .written:
            statusBarController?.showTransientStatusTooltip(
                L10n.tr("codeCard.copied", fallback: "已复制代码卡片图像")
            )
        case .superseded:
            pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            statusBarController?.showTransientStatusTooltip("剪贴板已更新，已取消旧复制")
        case .failed:
            pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            showAlert(title: "复制失败", message: "写入剪贴板失败，请重试。")
        }
    }

    private func pinCodeCardImage(_ image: CGImage, pointSize: CGSize, hasBakedShadow: Bool) {
        guard let screen = activeMouseScreen() else { return }
        let fittedSize = PinGeometry.initialImagePointSize(
            pixelSize: pointSize,
            screenScale: 1.0,
            visibleFrame: screen.visibleFrame
        )
        let frame = PinGeometry.cascadeFrame(
            size: fittedSize,
            in: screen.visibleFrame,
            cascadeIndex: pinManager.cascadeIndex
        )
        pinManager.cascadeIndex += 1
        pinManager.addPin(image: image, frame: frame, hasBakedShadow: hasBakedShadow)
        statusBarController?.showTransientStatusTooltip(
            L10n.tr("codeCard.pinned", fallback: "已创建代码卡片贴图")
        )
    }
}
