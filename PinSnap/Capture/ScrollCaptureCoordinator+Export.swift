import AppKit
import CoreGraphics

extension ScrollCaptureCoordinator {
    enum ExportAction {
        case copy
        case pin
        case savePNG
    }

    struct ExportBundle: Sendable {
        let image: CGImage
        let stitchedWidth: Int
        let stitchedHeight: Int
        let didApplyStyle: Bool
    }

    func bindPanelActions(_ panel: ScrollPreviewPanel) {
        panel.onCopy = { [weak self] in self?.performExport(.copy) }
        panel.onPin = { [weak self] in self?.performExport(.pin) }
        panel.onSavePNG = { [weak self] in self?.performExport(.savePNG) }
        panel.onDone = { [weak self] in self?.doneCapture() }
        panel.onContinue = { [weak self] in self?.continueCapture() }
        panel.onPermissionRecheck = { [weak self] in self?.recheckPermission() }
        panel.onCancel = { [weak self] in self?.cancel() }
    }

    func performExport(_ action: ExportAction) {
        guard isActive, !isExporting, hasCommittedFrame, let request = activeRequest else { return }
        isExporting = true
        doneTask?.cancel()
        doneTask = nil
        // One-click export stops live capture immediately. Cancelled/failed exports land in resumable `finished`.
        stopActiveSource()
        phase = .finished
        interruptionReason = nil
        let generation = sessionGeneration

        previewPanel?.setExportEnabled(false)
        previewPanel?.setDoneEnabled(false)
        previewPanel?.setContinueVisible(false)
        previewPanel?.setPermissionRecheckVisible(false)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: L10n.tr("scroll.status.rendering"),
            isWarning: false
        )

        exportTask = Task { [weak self] in
            guard let self else { return }
            let (unstyled, styled) = await renderExportImages(
                style: request.exportStyle,
                scale: request.screenScale
            )
            guard isCurrentSession(generation), !Task.isCancelled else { return }
            guard let unstyled else {
                landInFinishedAfterExport(status: L10n.tr("scroll.error.renderFailed"), isWarning: true)
                onError?(L10n.tr("scroll.error.renderFailed"))
                return
            }
            let bundle = ExportBundle(
                image: styled ?? unstyled,
                stitchedWidth: unstyled.width,
                stitchedHeight: unstyled.height,
                didApplyStyle: styled != nil
            )
            await handleExportBundle(bundle, request: request, action: action, generation: generation)
            if isCurrentSession(generation) {
                exportTask = nil
            }
        }
    }

    private func renderExportImages(style: ExportStyle, scale: CGFloat) async -> (CGImage?, CGImage?) {
        // Render both unstyled and styled output off the main thread so shadow blur never blocks UI.
        let result = await asyncOnPipeline { box -> (CGImage?, CGImage?) in
            guard let unstyled = box.pipeline.renderExportImage() else { return (nil, nil) }
            let styled = PerformanceSignpost.measure("ScrollExportStyle") {
                style.isDefault ? nil : RenderEngine.applyExportStyle(
                    to: unstyled,
                    style: style,
                    scale: scale
                )
            }
            return (unstyled, styled)
        }
        return result ?? (nil, nil)
    }

    func landInFinishedAfterExport(status: String, isWarning: Bool) {
        guard isActive else { return }
        isExporting = false
        phase = .finished
        interruptionReason = nil
        previewPanel?.setExportEnabled(hasCommittedFrame)
        previewPanel?.setDoneEnabled(false)
        previewPanel?.setContinueVisible(!isLimitReached && !isScreenConfigInvalid)
        previewPanel?.setPermissionRecheckVisible(false)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: status,
            isWarning: isWarning
        )
    }

    func reportExportError(_ message: String) {
        landInFinishedAfterExport(status: message, isWarning: true)
        onError?(message)
    }

    func autoSaveIfNeeded(_ image: CGImage) {
        exportPostProcessor.autoSaveIfNeeded(image) { [weak self] result in
            self?.onStatusMessage?(ExportPostProcessor.statusMessage(for: result))
        }
    }

    private func handleExportBundle(
        _ bundle: ExportBundle,
        request: ScrollCaptureRequest,
        action: ExportAction,
        generation: UInt64
    ) async {
        switch action {
        case .copy:
            await handleCopyExport(bundle: bundle, request: request, generation: generation)
        case .pin:
            let size = CGSize(width: bundle.image.width, height: bundle.image.height)
            let targetVisible = currentVisibleFrame(for: request)
            let allVisible = NSScreen.screens.map(\.visibleFrame)
            let frame = PinGeometry.pinFrame(
                pixelSize: size,
                scale: request.screenScale,
                targetVisibleFrame: targetVisible,
                allVisibleFrames: allVisible.isEmpty ? [targetVisible] : allVisible
            )
            pinManager.addPin(
                image: bundle.image,
                frame: frame,
                hasBakedShadow: bundle.didApplyStyle && request.exportStyle.shadowEnabled,
                hasBakedCornerRadius: bundle.didApplyStyle && request.exportStyle.cornerRadius > 0
            )
            finishSession(notify: true)
            onStatusMessage?(L10n.tr("scroll.status.pinned"))
            autoSaveIfNeeded(bundle.image)
        case .savePNG:
            await handleSave(bundle: bundle, generation: generation)
        }
    }

    private func handleSave(bundle: ExportBundle, generation: UInt64) async {
        borderWindow?.orderOut(nil)
        previewPanel?.orderOut(nil)
        let result: ImageSaveResult = if let savePNGHandler {
            await savePNGHandler(bundle.image)
        } else {
            await imageSaveService.saveImageWithPanelAsync(bundle.image)
        }
        guard !Task.isCancelled, isCurrentSession(generation) else { return }
        switch result {
        case .saved:
            finishSession(notify: true)
            onStatusMessage?(L10n.tr("scroll.status.saved"))
        case .cancelled:
            restorePanelsForExport()
            landInFinishedAfterExport(status: L10n.tr("scroll.status.saveCancelled"), isWarning: false)
        case let .failed(message):
            restorePanelsForExport()
            reportExportError(message)
        }
    }

    private func restorePanelsForExport() {
        borderWindow?.orderFrontRegardless()
        previewPanel?.orderFrontRegardless()
    }

    private func currentVisibleFrame(for request: ScrollCaptureRequest) -> CGRect {
        let matched = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == request.displayID
        }
        return matched?.visibleFrame ?? NSScreen.screens.first?.visibleFrame ?? request.visibleFrame
    }
}
