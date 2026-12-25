import AppKit
import Foundation

extension ScrollCaptureCoordinator {
    var temporaryPNGWriter: (@MainActor (CGImage) async -> URL?)? {
        get { fileCopyService.temporaryPNGWriter }
        set { fileCopyService.temporaryPNGWriter = newValue }
    }

    func updateCopyAsFileEnabled(_ enabled: Bool) {
        isCopyAsFileEnabled = enabled
    }

    var canResumeAfterExport: Bool {
        !isLimitReached && !isScreenConfigInvalid && !needsBaselineReset && !Task.isCancelled
    }

    func isCurrentSession(_ generation: UInt64) -> Bool {
        isActive && sessionGeneration == generation
    }

    func stopSamplingTask() {
        samplingTask?.cancel()
        samplingTask = nil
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
                status: L10n.tr("scroll.status.displayChanged"),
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

    func handleCopyExport(
        bundle: ScrollStitchingWorker.ExportBundle,
        request: ScrollCaptureRequest,
        generation: UInt64
    ) async -> ExportRecovery? {
        guard isCopyAsFileEnabled else {
            let pointSize = CGSize(
                width: CGFloat(bundle.image.width) / max(request.screenScale, 1),
                height: CGFloat(bundle.image.height) / max(request.screenScale, 1)
            )
            guard pasteboardService.writeImage(bundle.image, pointSize: pointSize) else {
                reportExportError(L10n.tr("common.clipboardWriteFailed"))
                return defaultResumeRecovery
            }
            finishSession(notify: true)
            onStatusMessage?(copySuccessMessage(forHeight: bundle.image.height))
            autoSaveIfNeeded(bundle.image)
            return nil
        }

        let outcome = await fileCopyService.copyAsFile(bundle.image, shouldCommit: { [weak self] in
            self?.isCopyAsFileEnabled ?? true
        })
        guard !Task.isCancelled, isCurrentSession(generation) else { return nil }
        switch outcome {
        case .written:
            finishSession(notify: true)
            onStatusMessage?(copySuccessMessage(forHeight: bundle.image.height))
            autoSaveIfNeeded(bundle.image)
            return nil
        case .superseded:
            reportExportError(L10n.tr("scroll.fileCopy.superseded"))
            return defaultResumeRecovery
        case .encodeFailed, .writeFailed:
            reportExportError(L10n.tr("common.clipboardWriteFailed"))
            return defaultResumeRecovery
        case .cancelled:
            return (L10n.tr("scroll.status.copyCancelled"), false)
        }
    }

    private func copySuccessMessage(forHeight height: Int) -> String {
        if height > ScrollStitchLimits.oversizedClipboardHeight {
            return L10n.tr("scroll.copy.oversized")
        }
        if isCopyAsFileEnabled {
            return L10n.tr("scroll.copy.file")
        }
        return L10n.tr("scroll.copy.image")
    }
}
