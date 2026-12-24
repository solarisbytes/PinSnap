import AppKit
import CoreGraphics

extension ScrollCaptureCoordinator {
    enum ExportAction {
        case copy
        case pin
        case savePNG
    }

    func bindPanelActions(_ panel: ScrollPreviewPanel) {
        panel.onCopy = { [weak self] in self?.performExport(.copy) }
        panel.onPin = { [weak self] in self?.performExport(.pin) }
        panel.onSavePNG = { [weak self] in self?.performExport(.savePNG) }
        panel.onResume = { [weak self] in self?.resumeSampling() }
        panel.onCancel = { [weak self] in self?.cancel() }
    }

    func handleScreenParametersChanged() {
        guard isActive, let request = activeRequest else { return }
        let matched = NSScreen.screens.first(where: { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == request.displayID
        })
        guard let screen = matched,
              screen.frame == request.screenFrame,
              abs(screen.backingScaleFactor - request.screenScale) < 0.01
        else {
            isPaused = true
            isScreenConfigInvalid = true
            stopSamplingTask()
            borderWindow?.setStatusColor(.systemOrange)
            previewPanel?.setResumeVisible(false)
            previewPanel?.updatePreview(
                thumbnail: nil,
                width: lastStitchedWidth,
                height: lastStitchedHeight,
                status: "显示器已变化，请导出或取消",
                isWarning: true
            )
            if let fallbackVisible = NSScreen.screens.first?.visibleFrame, let panel = previewPanel {
                let clamped = PinGeometry.clampFrame(panel.frame, toVisibleScreens: [fallbackVisible])
                panel.setFrame(clamped, display: true)
            }
            return
        }
        if let panel = previewPanel {
            let nextFrame = ScrollPreviewPanel.preferredFrame(
                panelSize: panel.frame.size,
                beside: request.globalSelectionRect,
                in: screen.visibleFrame
            )
            panel.setFrame(nextFrame, display: true)
        }
    }

    func runSamplingLoop(
        request: ScrollCaptureRequest,
        worker: ScrollStitchingWorker,
        generation: UInt64
    ) async {
        let capturePixelSize = CGSize(
            width: request.screenFrame.width * request.screenScale,
            height: request.screenFrame.height * request.screenScale
        )
        while !Task.isCancelled, isCurrentSession(generation), !isPaused {
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return
            }
            guard !Task.isCancelled, isCurrentSession(generation), !isPaused else { return }
            let keepGoing = await captureAndStitchStep(
                request: request,
                worker: worker,
                pixelSize: capturePixelSize,
                generation: generation
            )
            if !keepGoing { return }
        }
    }

    private func captureAndStitchStep(
        request: ScrollCaptureRequest,
        worker: ScrollStitchingWorker,
        pixelSize: CGSize,
        generation: UInt64
    ) async -> Bool {
        do {
            let fullImage = try await screenCaptureService.captureFullScreen(
                displayID: request.displayID,
                pixelSize: pixelSize,
                excludingWindowNumbers: currentExcludedWindowNumbers()
            )
            guard !Task.isCancelled, isCurrentSession(generation), !isPaused else { return false }
            guard let snapshot = await worker.appendFullFrame(
                fullImage,
                localSelectionRect: request.localSelectionRect,
                screenSize: request.screenFrame.size
            ) else {
                return true
            }
            guard !Task.isCancelled, isCurrentSession(generation) else { return false }
            applySnapshot(snapshot)
            if snapshot.isLimitReached {
                isLimitReached = true
                isPaused = true
                stopSamplingTask()
                return false
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard isCurrentSession(generation) else { return false }
            handleSamplingError(error)
            return false
        }
    }

    private func handleSamplingError(_ error: Error) {
        logger.error("滚动截图帧采集失败: \(error.localizedDescription, privacy: .public)")
        isPaused = true
        borderWindow?.setStatusColor(.systemOrange)
        previewPanel?.setResumeVisible(true)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: "采样中断，可点击“继续”重试或直接导出",
            isWarning: true
        )
    }

    private struct SnapshotPresentation {
        let statusText: String
        let isWarning: Bool
        let borderColor: NSColor
        let thumbnail: CGImage?
    }

    private func presentation(for snapshot: ScrollStitchingWorker.Snapshot) -> SnapshotPresentation? {
        switch snapshot.status {
        case .initialized:
            .init(
                statusText: "请缓慢向下滚动",
                isWarning: false,
                borderColor: .controlAccentColor,
                thumbnail: snapshot.thumbnail
            )
        case .appended:
            .init(
                statusText: "已拼接 \(snapshot.frameCount) 帧，继续向下滚动",
                isWarning: false,
                borderColor: .controlAccentColor,
                thumbnail: snapshot.thumbnail
            )
        case .unchanged:
            nil
        case .scrolledUp:
            .init(statusText: "检测到向上回滚，已忽略重复内容", isWarning: false, borderColor: .controlAccentColor, thumbnail: nil)
        case .noOverlap:
            .init(statusText: "滚动过快，请稍慢向下滚动", isWarning: true, borderColor: .systemOrange, thumbnail: nil)
        case .widthMismatch:
            .init(statusText: "采集宽度变化，已忽略该帧", isWarning: true, borderColor: .systemOrange, thumbnail: nil)
        case .invalidFrame:
            .init(statusText: "帧尺寸异常，已跳过", isWarning: true, borderColor: .systemOrange, thumbnail: nil)
        case .limitReached:
            .init(
                statusText: "已达最大高度上限，请完成导出",
                isWarning: true,
                borderColor: .systemOrange,
                thumbnail: snapshot.thumbnail
            )
        }
    }

    func applySnapshot(_ snapshot: ScrollStitchingWorker.Snapshot) {
        if snapshot.width > 0 { lastStitchedWidth = snapshot.width }
        if snapshot.height > 0 { lastStitchedHeight = snapshot.height }
        if case .limitReached = snapshot.status {
            isLimitReached = true
            previewPanel?.setResumeVisible(false)
        }
        guard let panel = previewPanel, let presentation = presentation(for: snapshot) else { return }
        borderWindow?.setStatusColor(presentation.borderColor)
        panel.updatePreview(
            thumbnail: presentation.thumbnail,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: presentation.statusText,
            isWarning: presentation.isWarning
        )
    }

    func performExport(_ action: ExportAction) {
        guard isActive, !isExporting, let request = activeRequest, let worker else { return }
        isExporting = true
        isPaused = true
        stopSamplingTask()
        previewPanel?.setResumeVisible(false)
        previewPanel?.setExportEnabled(false)
        let generation = sessionGeneration

        exportTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if isCurrentSession(generation) {
                    exportTask = nil
                    isExporting = false
                }
            }
            guard let bundle = await worker.renderExportBundle(
                style: request.exportStyle,
                scale: request.screenScale
            ) else {
                guard isCurrentSession(generation) else { return }
                previewPanel?.setExportEnabled(true)
                onError?("无法生成长截图图像，请重试。")
                return
            }
            guard !Task.isCancelled, isCurrentSession(generation) else { return }
            await handleExportBundle(bundle, request: request, action: action, generation: generation)
        }
    }

    private func handleExportBundle(
        _ bundle: ScrollStitchingWorker.ExportBundle,
        request: ScrollCaptureRequest,
        action: ExportAction,
        generation: UInt64
    ) async {
        switch action {
        case .copy:
            let pointSize = CGSize(
                width: CGFloat(bundle.image.width) / max(request.screenScale, 1),
                height: CGFloat(bundle.image.height) / max(request.screenScale, 1)
            )
            let ok = isCopyAsFileEnabled
                ? await pasteboardService.writeImageAsFileURLAsync(bundle.image)
                : pasteboardService.writeImage(bundle.image, pointSize: pointSize)
            guard !Task.isCancelled, isCurrentSession(generation) else { return }
            if ok {
                let message = copySuccessMessage(forHeight: bundle.image.height)
                finishSession(notify: true)
                onStatusMessage?(message)
            } else {
                previewPanel?.setExportEnabled(true)
                onError?("写入剪贴板失败，请重试。")
            }
        case .pin:
            let size = PinGeometry.initialImagePointSize(
                pixelSize: CGSize(width: bundle.image.width, height: bundle.image.height),
                screenScale: request.screenScale,
                visibleFrame: request.visibleFrame
            )
            let frame = PinGeometry.cascadeFrame(size: size, in: request.visibleFrame, cascadeIndex: 0)
            pinManager.addPin(
                image: bundle.image,
                frame: frame,
                hasBakedShadow: bundle.didApplyStyle && request.exportStyle.shadowEnabled
            )
            finishSession(notify: true)
            onStatusMessage?("已生成长截图贴图")
        case .savePNG:
            await handleSavePNG(bundle: bundle, generation: generation)
        }
    }

    private func copySuccessMessage(forHeight height: Int) -> String {
        if height > ScrollStitchLimits.oversizedClipboardHeight {
            return "已复制长图（尺寸较大，部分应用可能限制粘贴）"
        }
        if isCopyAsFileEnabled {
            return "已复制长截图文件"
        }
        return "已复制长截图"
    }

    private func restorePanelsForExport() {
        borderWindow?.orderFrontRegardless()
        previewPanel?.setExportEnabled(true)
        previewPanel?.orderFrontRegardless()
    }

    private func handleSavePNG(bundle: ScrollStitchingWorker.ExportBundle, generation: UInt64) async {
        borderWindow?.orderOut(nil)
        previewPanel?.orderOut(nil)
        let result = await imageSaveService.savePNGAsync(bundle.image)
        guard !Task.isCancelled, isCurrentSession(generation) else { return }
        switch result {
        case .saved:
            finishSession(notify: true)
            onStatusMessage?("已保存长截图 PNG")
        case .cancelled:
            restorePanelsForExport()
            previewPanel?.updatePreview(
                thumbnail: nil,
                width: bundle.stitchedWidth,
                height: bundle.stitchedHeight,
                status: "已取消保存，可继续导出"
            )
        case let .failed(message):
            restorePanelsForExport()
            onError?(message)
        }
    }
}
