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

    func handleCopyExport(
        bundle: ScrollCaptureCoordinator.ExportBundle,
        request: ScrollCaptureRequest,
        generation: UInt64
    ) async {
        guard isCopyAsFileEnabled else {
            let pointSize = CGSize(
                width: CGFloat(bundle.image.width) / max(request.screenScale, 1),
                height: CGFloat(bundle.image.height) / max(request.screenScale, 1)
            )
            guard pasteboardService.writeImage(bundle.image, pointSize: pointSize) else {
                reportExportError(L10n.tr("common.clipboardWriteFailed"))
                return
            }
            finishSession(notify: true)
            onStatusMessage?(copySuccessMessage(forHeight: bundle.image.height))
            autoSaveIfNeeded(bundle.image)
            return
        }

        let outcome = await fileCopyService.copyAsFile(bundle.image, shouldCommit: { [weak self] in
            self?.isCopyAsFileEnabled ?? true
        })
        guard !Task.isCancelled, isCurrentSession(generation) else { return }
        switch outcome {
        case .written:
            finishSession(notify: true)
            onStatusMessage?(copySuccessMessage(forHeight: bundle.image.height))
            autoSaveIfNeeded(bundle.image)
        case .superseded:
            reportExportError(L10n.tr("scroll.fileCopy.superseded"))
        case .encodeFailed, .writeFailed:
            reportExportError(L10n.tr("common.clipboardWriteFailed"))
        case .cancelled:
            landInFinishedAfterExport(status: L10n.tr("scroll.status.copyCancelled"), isWarning: false)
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
