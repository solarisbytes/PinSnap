import Foundation

extension ScrollCaptureCoordinator {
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
                reportExportError("写入剪贴板失败，请重试。")
                return defaultResumeRecovery
            }
            finishSession(notify: true)
            onStatusMessage?(copySuccessMessage(forHeight: bundle.image.height))
            return nil
        }

        let expectedChangeCount = pasteboardService.changeCount
        let url: URL? = if let temporaryPNGWriter {
            await temporaryPNGWriter(bundle.image)
        } else {
            await pasteboardService.writeTemporaryPNGAsync(bundle.image)
        }
        guard let url else {
            guard !Task.isCancelled, isCurrentSession(generation) else { return nil }
            reportExportError("写入剪贴板失败，请重试。")
            return defaultResumeRecovery
        }
        // 后台编码完成后必须再次确认会话未取消且未结束，才允许触碰用户剪贴板。
        guard !Task.isCancelled, isCurrentSession(generation) else {
            pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            return nil
        }
        switch pasteboardService.writeImageFileURLIfUnchanged(
            url,
            expectedChangeCount: expectedChangeCount
        ) {
        case .written:
            finishSession(notify: true)
            onStatusMessage?(copySuccessMessage(forHeight: bundle.image.height))
            return nil
        case .superseded:
            pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            reportExportError("剪贴板已有更新的内容，本次长图未覆盖剪贴板")
            return defaultResumeRecovery
        case .failed:
            pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            reportExportError("写入剪贴板失败，请重试。")
            return defaultResumeRecovery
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
}
