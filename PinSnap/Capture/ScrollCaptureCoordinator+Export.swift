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

    func runSamplingLoop(
        request: ScrollCaptureRequest,
        worker: ScrollStitchingWorker,
        generation: UInt64
    ) async {
        let capturePixelSize = request.screenPixelSize
        while !Task.isCancelled, isCurrentSession(generation), !isPaused {
            let stepStart = ContinuousClock.now
            let keepGoing = await captureAndStitchStep(
                request: request,
                worker: worker,
                pixelSize: capturePixelSize,
                generation: generation
            )
            if !keepGoing { return }
            let elapsed = stepStart.duration(to: .now)
            let targetInterval = effectivePollInterval()
            let remaining = targetInterval - elapsed
            let sleepDuration = remaining > .milliseconds(10) ? remaining : .milliseconds(10)
            do {
                try await Task.sleep(for: sleepDuration)
            } catch {
                return
            }
        }
    }

    /// 静止无变化时阶梯退避以降低 CPU/电量消耗，任意滚动或状态变化立即恢复高速采样。
    private func effectivePollInterval() -> Duration {
        if consecutiveUnchangedCount >= 10 {
            return max(pollInterval, .milliseconds(200))
        }
        if consecutiveUnchangedCount >= 4 {
            return max(pollInterval, .milliseconds(120))
        }
        return pollInterval
    }

    private func captureAndStitchStep(
        request: ScrollCaptureRequest,
        worker: ScrollStitchingWorker,
        pixelSize: CGSize,
        generation: UInt64
    ) async -> Bool {
        do {
            let regionImage = try await screenCaptureService.captureRegion(
                displayID: request.displayID,
                localSelectionRect: request.localSelectionRect,
                screenSize: request.screenFrame.size,
                screenPixelSize: pixelSize,
                excludingWindowNumbers: currentExcludedWindowNumbers()
            )
            guard !Task.isCancelled, isCurrentSession(generation), !isPaused else { return false }
            let snapshot = await worker.appendRegionImage(regionImage)
            guard !Task.isCancelled, isCurrentSession(generation) else { return false }
            return handleStitchSnapshot(snapshot)
        } catch is CancellationError {
            return false
        } catch {
            guard isCurrentSession(generation) else { return false }
            handleSamplingError(error)
            return false
        }
    }

    private func handleStitchSnapshot(_ snapshot: ScrollStitchingWorker.Snapshot) -> Bool {
        if snapshot.status == .noOverlap {
            consecutiveUnchangedCount = 0
            consecutiveNoOverlapCount += 1
            if consecutiveNoOverlapCount < maxConsecutiveNoOverlapFrames {
                isTransientNoOverlapWarning = true
                borderWindow?.setStatusColor(.systemOrange)
                previewPanel?.updatePreview(
                    thumbnail: nil,
                    width: lastStitchedWidth,
                    height: lastStitchedHeight,
                    status: "快速滚动中，正在重新对齐…",
                    isWarning: true
                )
                return true
            }
            isTransientNoOverlapWarning = false
            applySnapshot(snapshot)
            needsBaselineReset = true
            isPaused = true
            stopSamplingTask()
            return false
        }
        let hadTransientWarning = isTransientNoOverlapWarning || consecutiveNoOverlapCount > 0
        consecutiveNoOverlapCount = 0
        isTransientNoOverlapWarning = false
        if snapshot.status == .unchanged {
            consecutiveUnchangedCount += 1
            if hadTransientWarning {
                borderWindow?.setStatusColor(.controlAccentColor)
                previewPanel?.updatePreview(
                    thumbnail: nil,
                    width: lastStitchedWidth,
                    height: lastStitchedHeight,
                    status: "已恢复对齐，继续向下滚动",
                    isWarning: false
                )
            }
        } else {
            consecutiveUnchangedCount = 0
        }
        applySnapshot(snapshot)
        if snapshot.isLimitReached {
            isLimitReached = true
            isPaused = true
            stopSamplingTask()
            return false
        }
        return true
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
            .init(
                statusText: "滚动过快已暂停；点击“继续”从当前画面接续（跳过的区域不会拼入）",
                isWarning: true,
                borderColor: .systemOrange,
                thumbnail: nil
            )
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
        } else if snapshot.status == .noOverlap {
            previewPanel?.setResumeVisible(true)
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
        let wasPausedBeforeExport = isPaused || needsBaselineReset
        isExporting = true
        isPaused = true
        stopSamplingTask()
        prepareUIForExport()
        let generation = sessionGeneration

        exportTask = Task { [weak self] in
            guard let self else { return }
            var recovery: ExportRecovery?
            defer {
                if isCurrentSession(generation) {
                    exportTask = nil
                    isExporting = false
                    if wasPausedBeforeExport || needsBaselineReset {
                        isPaused = true
                        previewPanel?.setResumeVisible(!isLimitReached && !isScreenConfigInvalid)
                        if let recovery, recovery.isWarning {
                            previewPanel?.updatePreview(
                                thumbnail: nil,
                                width: lastStitchedWidth,
                                height: lastStitchedHeight,
                                status: recovery.status,
                                isWarning: true
                            )
                        }
                    } else if let recovery {
                        resumeSampling(statusMessage: recovery.status, statusIsWarning: recovery.isWarning)
                    }
                }
            }
            guard let bundle = await worker.renderExportBundle(
                style: request.exportStyle,
                scale: request.screenScale
            ) else {
                guard isCurrentSession(generation) else { return }
                reportExportError("无法生成长截图图像，请重试。")
                recovery = defaultResumeRecovery
                return
            }
            guard !Task.isCancelled, isCurrentSession(generation) else { return }
            recovery = await handleExportBundle(bundle, request: request, action: action, generation: generation)
        }
    }

    private func prepareUIForExport() {
        previewPanel?.setResumeVisible(false)
        previewPanel?.setExportEnabled(false)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: "正在合成长截图…",
            isWarning: false
        )
    }

    typealias ExportRecovery = (status: String, isWarning: Bool)

    var defaultResumeRecovery: ExportRecovery? {
        canResumeAfterExport ? ("已恢复采样，请继续向下滚动", false) : nil
    }

    func reportExportError(_ message: String) {
        previewPanel?.setExportEnabled(true)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: message,
            isWarning: true
        )
        onError?(message)
    }

    private func handleExportBundle(
        _ bundle: ScrollStitchingWorker.ExportBundle,
        request: ScrollCaptureRequest,
        action: ExportAction,
        generation: UInt64
    ) async -> ExportRecovery? {
        switch action {
        case .copy:
            return await handleCopyExport(bundle: bundle, request: request, generation: generation)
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
                hasBakedShadow: bundle.didApplyStyle && request.exportStyle.shadowEnabled
            )
            finishSession(notify: true)
            onStatusMessage?("已生成长截图贴图")
            return nil
        case .savePNG:
            return await handleSavePNG(bundle: bundle, generation: generation)
        }
    }

    private func currentVisibleFrame(for request: ScrollCaptureRequest) -> CGRect {
        let matched = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == request.displayID
        }
        return matched?.visibleFrame ?? NSScreen.screens.first?.visibleFrame ?? request.visibleFrame
    }

    private func restorePanelsForExport() {
        borderWindow?.orderFrontRegardless()
        previewPanel?.setExportEnabled(true)
        previewPanel?.orderFrontRegardless()
    }

    private func handleSavePNG(
        bundle: ScrollStitchingWorker.ExportBundle,
        generation: UInt64
    ) async -> ExportRecovery? {
        borderWindow?.orderOut(nil)
        previewPanel?.orderOut(nil)
        let result: ImageSaveResult = if let savePNGHandler {
            await savePNGHandler(bundle.image)
        } else {
            await imageSaveService.savePNGAsync(bundle.image)
        }
        guard !Task.isCancelled, isCurrentSession(generation) else { return nil }
        switch result {
        case .saved:
            finishSession(notify: true)
            onStatusMessage?("已保存长截图 PNG")
            return nil
        case .cancelled:
            restorePanelsForExport()
            guard canResumeAfterExport else {
                previewPanel?.updatePreview(
                    thumbnail: nil,
                    width: bundle.stitchedWidth,
                    height: bundle.stitchedHeight,
                    status: "已取消保存，可完成导出",
                    isWarning: false
                )
                return nil
            }
            return ("已恢复采样，请继续向下滚动", false)
        case let .failed(message):
            restorePanelsForExport()
            guard canResumeAfterExport else {
                reportExportError(message)
                return nil
            }
            onError?(message)
            return ("已恢复采样（上次保存未完成，可重试导出）", true)
        }
    }
}
