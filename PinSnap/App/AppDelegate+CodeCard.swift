import AppKit

extension AppDelegate {
    private func canOpenCodeCard() -> Bool {
        !captureManager.hasActiveSession
            && !captureManager.isCapturingTransition
            && !captureManager.scrollCaptureCoordinator.isActive
    }

    func openCodeCardFromClipboardOrBlank() {
        guard canOpenCodeCard() else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("common.captureInProgress"))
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
                existing.showWindowAndActivate(code: text, title: "", language: .auto)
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
            controller.showWindowAndActivate(code: text, title: "", language: .auto)
            return
        }
        if let errorMessage = clip.errorMessage {
            statusBarController?.showTransientStatusTooltip(errorMessage)
        }
        openCodeCard(initialCode: nil, title: nil, language: nil)
    }

    func openCodeCard(initialCode: String?, title: String?, language: CodeLanguage?) {
        guard canOpenCodeCard() else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("common.captureInProgress"))
            return
        }
        delayedCaptureController.cancel()
        let controller = ensureCodeCardWindowController()
        controller.showWindowAndActivate(code: initialCode, title: title, language: language)
    }

    @discardableResult
    func openCodeCard(fromFileURL url: URL) async -> Bool {
        guard canOpenCodeCard() else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("common.captureInProgress"))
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
            logger.info("Rejected source file load: code=\(String(describing: error), privacy: .public)")
            statusBarController?.showTransientStatusTooltip(error.userMessage)
            return false
        }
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
                    self?.showAlert(title: L10n.tr("common.saveFailedTitle"), message: message)
                }
            }
        }
        controller.onQuickSaveImage = { [weak self] image in
            self?.performQuickSaveFromPin(image)
        }
        controller.onPinImage = { [weak self] image, pointSize, hasBakedShadow, hasBakedCornerRadius in
            self?.pinCodeCardImage(
                image,
                pointSize: pointSize,
                hasBakedShadow: hasBakedShadow,
                hasBakedCornerRadius: hasBakedCornerRadius
            )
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
                L10n.tr("codeCard.copied")
            )
            autoSaveExportedImage(image)
        } else {
            showAlert(title: L10n.tr("common.copyFailedTitle"), message: L10n.tr("common.clipboardWriteFailed"))
        }
    }

    private func copyCodeCardImageAsFile(_ image: CGImage) {
        codeCardCopyTask?.cancel()
        codeCardCopyRequestID &+= 1
        let requestID = codeCardCopyRequestID
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.codeCardCopyRequestID == requestID {
                    self.codeCardCopyTask = nil
                }
            }
            let outcome = await captureManager.fileCopyService.copyAsFile(
                image,
                shouldCommit: { [weak self] in
                    self?.captureManager.isCopyAsFileEnabled ?? false
                }
            )
            guard !Task.isCancelled, codeCardCopyRequestID == requestID else { return }
            switch outcome {
            case .written:
                statusBarController?.showTransientStatusTooltip(
                    L10n.tr("codeCard.copied")
                )
                autoSaveExportedImage(image)
            case .superseded:
                statusBarController?.showTransientStatusTooltip(L10n.tr("codeCard.copySuperseded"))
            case .encodeFailed:
                showAlert(title: L10n.tr("common.copyFailedTitle"), message: L10n.tr("codecard.tempFileWriteFailed"))
            case .writeFailed:
                showAlert(title: L10n.tr("common.copyFailedTitle"), message: L10n.tr("common.clipboardWriteFailed"))
            case .cancelled:
                break
            }
        }
        codeCardCopyTask = task
    }

    func cancelPendingCodeCardFileCopy() {
        codeCardCopyRequestID &+= 1
        codeCardCopyTask?.cancel()
        codeCardCopyTask = nil
    }

    private func pinCodeCardImage(
        _ image: CGImage,
        pointSize: CGSize,
        hasBakedShadow: Bool,
        hasBakedCornerRadius: Bool
    ) {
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
        pinManager.addPin(
            image: image,
            frame: frame,
            hasBakedShadow: hasBakedShadow,
            hasBakedCornerRadius: hasBakedCornerRadius,
            cornerRadius: 0
        )
        statusBarController?.showTransientStatusTooltip(
            L10n.tr("codeCard.pinned")
        )
        autoSaveExportedImage(image)
    }
}
