import AppKit

extension AppDelegate {
    func restoreAllMouseEvents() {
        let restoredCount = pinManager.restoreAllMouseEvents()
        logger.info("Restored mouse interaction; restored pins: \(restoredCount, privacy: .public)")
        let tip = restoredCount > 0 ? L10n.format("pin.restoreMouse.restored", restoredCount) : L10n
            .tr("pin.restoreMouse.none")
        statusBarController?.showTransientStatusTooltip(tip)
        statusBarController?.refreshMenu()
    }

    func toggleAllPinsVisibility() {
        guard !pinManager.items.isEmpty else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("pin.none"))
            return
        }
        let hidden = pinManager.toggleAllPinsVisibility()
        statusBarController?
            .showTransientStatusTooltip(hidden ? L10n.tr("pin.visibility.hidden") : L10n.tr("pin.visibility.shown"))
        statusBarController?.refreshMenu()
    }

    func reopenLastClosedPin() {
        if pinManager.reopenLastClosedPin() != nil {
            statusBarController?.showTransientStatusTooltip(L10n.tr("pin.reopen.success"))
        } else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("pin.reopen.none"))
        }
        statusBarController?.refreshMenu()
    }

    func closeAllPins() {
        let count = pinManager.items.count
        guard count > 0 else { return }
        pinManager.closeAll(recordForReopen: true)
        statusBarController?.showTransientStatusTooltip(L10n.format("pin.closeAll.count", count))
        statusBarController?.refreshMenu()
    }

    func openWhiteboard(colorHex: String? = nil, width: Int? = nil, height: Int? = nil) {
        guard let screen = activeMouseScreen() else {
            showAlert(
                title: L10n.tr("whiteboard.error.title"),
                message: L10n.tr("whiteboard.error.noScreen")
            )
            return
        }
        let saved = whiteboardPreferencesStore.load()
        let effective = WhiteboardPreferences.normalized(
            backgroundColorHex: colorHex,
            width: width,
            height: height,
            fallback: saved
        )
        pinManager.addWhiteboardPin(preferences: effective, on: screen, autoStartAnnotation: true)
    }

    func performQuickSaveFromPin(_ image: CGImage) {
        Task { [weak self, imageSaveService] in
            let result = await imageSaveService.quickSaveAsync(image)
            guard let self else { return }
            switch result {
            case let .saved(url):
                statusBarController?.showTransientStatusTooltip(L10n.format("common.savedPath", url.lastPathComponent))
            case let .needsDirectorySelection(message):
                statusBarController?.showTransientStatusTooltip(message)
                openShortcutSettings(initialTab: .save)
            case let .failed(message):
                showAlert(title: L10n.tr("common.saveFailedTitle"), message: message)
            }
        }
    }

    func replacePinFromClipboard(_ item: PinItem) {
        Task { [weak self] in
            guard let self else { return }
            guard let payload = await pasteboardService.readPinPayload() else {
                let message = pasteboardService.lastReadErrorMessage ?? L10n.tr("pin.replace.none")
                statusBarController?.showTransientStatusTooltip(message)
                return
            }
            guard pinManager.items.contains(where: { $0.id == item.id }),
                  let screen = item.window.screen ?? activeMouseScreen()
            else { return }
            pinManager.replaceContent(of: item, with: payload, on: screen)
        }
    }

    func handlePinAction() {
        if captureManager.activeSession != nil {
            captureManager.pinCurrentSelection()
            return
        }
        if captureManager.scrollCaptureCoordinator.isActive {
            statusBarController?.showTransientStatusTooltip(L10n.tr("pin.scrollCaptureBusy"))
            return
        }
        if captureManager.isCapturingTransition { return }
        guard !isReadingClipboardForPin else { return }
        isReadingClipboardForPin = true
        clipboardPinTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isReadingClipboardForPin = false
                self.clipboardPinTask = nil
            }
            await createClipboardPinFromPasteboard()
        }
    }

    private func createClipboardPinFromPasteboard() async {
        guard let payload = await pasteboardService.readPinPayload() else {
            if !Task.isCancelled {
                let message = pasteboardService.lastReadErrorMessage ?? L10n.tr("pin.clipboard.none")
                statusBarController?.showTransientStatusTooltip(message)
                logger.info("Clipboard empty, oversized, or unsupported; no pin created")
            }
            return
        }
        guard !Task.isCancelled,
              !captureManager.hasActiveSession,
              !captureManager.isCapturingTransition,
              let screen = activeMouseScreen()
        else { return }
        pinManager.addClipboardPin(payload: payload, on: screen)
        if case let .image(image) = payload {
            autoSaveExportedImage(image)
        }
    }

    func autoSaveExportedImage(_ image: CGImage) {
        captureManager.exportPostProcessor.autoSaveIfNeeded(image) { [weak self] result in
            self?.statusBarController?.showTransientStatusTooltip(
                ExportPostProcessor.statusMessage(for: result)
            )
        }
    }
}
