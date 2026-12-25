import AppKit

extension CaptureManager {
    func pinCurrentSelection() {
        guard let session = activeSession else { return }
        guard !session.isSaveInProgress else {
            onStatusMessage?("正在保存 PNG，请完成或取消后再贴图")
            return
        }
        session.selectionView.commitActiveTextIfNeeded()
        session.finish(reason: .pin)
    }

    func exportSelection(from session: CaptureSession, reason: CaptureSession.FinishReason) -> String? {
        guard let cropped = session.croppedImage(), let globalRect = session.selectionGlobalRect() else {
            return "无法生成选区图像，请重新框选后重试。"
        }
        switch reason {
        case .copy:
            // “复制为文件”走 resolveFinishOutcome 中的后台编码路径，这里只处理内存图像复制。
            let success = pasteboardService.writeImage(cropped, pointSize: globalRect.size)
            if !success {
                return "写入剪贴板失败，请重试。"
            }
        case .pin:
            let hasBakedShadow = session.selectionView.activeExportStyle.shadowEnabled
            pinManager.addPin(image: cropped, frame: globalRect, hasBakedShadow: hasBakedShadow)
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG, .scrollCapture:
            break
        }
        return nil
    }
}
