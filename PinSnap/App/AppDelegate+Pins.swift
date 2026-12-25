import AppKit

extension AppDelegate {
    func restoreAllMouseEvents() {
        let restoredCount = pinManager.restoreAllMouseEvents()
        logger.info("恢复鼠标穿透交互完成，恢复贴图数量: \(restoredCount, privacy: .public)")
        let tip = restoredCount > 0 ? "已恢复 \(restoredCount) 个贴图交互" : "没有需要恢复的穿透贴图"
        statusBarController?.showTransientStatusTooltip(tip)
        statusBarController?.refreshMenu()
    }

    func toggleAllPinsVisibility() {
        guard !pinManager.items.isEmpty else {
            statusBarController?.showTransientStatusTooltip("当前没有贴图")
            return
        }
        let hidden = pinManager.toggleAllPinsVisibility()
        statusBarController?.showTransientStatusTooltip(hidden ? "已隐藏全部贴图" : "已显示全部贴图")
        statusBarController?.refreshMenu()
    }

    func reopenLastClosedPin() {
        if pinManager.reopenLastClosedPin() != nil {
            statusBarController?.showTransientStatusTooltip("已重新打开最近关闭的贴图")
        } else {
            statusBarController?.showTransientStatusTooltip("没有可恢复的已关闭贴图")
        }
        statusBarController?.refreshMenu()
    }

    func closeAllPins() {
        let count = pinManager.items.count
        guard count > 0 else { return }
        pinManager.closeAll(recordForReopen: true)
        statusBarController?.showTransientStatusTooltip("已关闭 \(count) 个贴图")
        statusBarController?.refreshMenu()
    }

    func openWhiteboard(colorHex: String? = nil, width: Int? = nil, height: Int? = nil) {
        guard let screen = activeMouseScreen() else {
            showAlert(
                title: L10n.tr("whiteboard.error.title", fallback: "白板贴图失败"),
                message: L10n.tr("whiteboard.error.noScreen", fallback: "未找到可用显示器。")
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
                statusBarController?.showTransientStatusTooltip("已保存 \(url.lastPathComponent)")
            case let .needsDirectorySelection(message):
                statusBarController?.showTransientStatusTooltip(message)
                openShortcutSettings(initialTab: .save)
            case let .failed(message):
                showAlert(title: "保存失败", message: message)
            }
        }
    }

    func replacePinFromClipboard(_ item: PinItem) {
        Task { [weak self] in
            guard let self else { return }
            guard let payload = await pasteboardService.readPinPayload() else {
                let message = pasteboardService.lastReadErrorMessage ?? "剪贴板中没有可替换的内容"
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
            statusBarController?.showTransientStatusTooltip("长截图进行中，请先完成或取消")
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
                let message = pasteboardService.lastReadErrorMessage ?? "剪贴板中没有可贴图的内容"
                statusBarController?.showTransientStatusTooltip(message)
                logger.info("剪贴板为空、超限或不支持，未创建贴图")
            }
            return
        }
        guard !Task.isCancelled,
              !captureManager.hasActiveSession,
              !captureManager.isCapturingTransition,
              let screen = activeMouseScreen()
        else { return }
        pinManager.addClipboardPin(payload: payload, on: screen)
    }
}
