import AppKit

extension AppDelegate {
    func runPinOCR(on image: CGImage) {
        pinOCRTask?.cancel()
        pinOCRRequestID &+= 1
        let requestID = pinOCRRequestID
        statusBarController?.showTransientStatusTooltip("正在识别贴图文字…")
        pinOCRTask = Task { [weak self, ocrService] in
            guard let self else { return }
            defer {
                if self.pinOCRRequestID == requestID {
                    self.pinOCRTask = nil
                }
            }
            do {
                let text = try await ocrService.recognizeText(in: image)
                guard !Task.isCancelled, pinOCRRequestID == requestID else { return }
                if pasteboardService.writeString(text) {
                    statusBarController?.showTransientStatusTooltip("已识别并复制文字")
                } else {
                    showAlert(title: "复制失败", message: "写入剪贴板失败，请重试。")
                }
            } catch is CancellationError {
                return
            } catch OCRError.noTextFound {
                guard !Task.isCancelled, pinOCRRequestID == requestID else { return }
                statusBarController?.showTransientStatusTooltip("未识别到文字，剪贴板未修改")
            } catch {
                guard !Task.isCancelled, pinOCRRequestID == requestID else { return }
                showAlert(title: "文字识别失败", message: "无法识别该贴图中的文字，请重试。")
            }
        }
    }

    func runPinBarcode(on image: CGImage) {
        pinBarcodeTask?.cancel()
        pinBarcodeRequestID &+= 1
        let requestID = pinBarcodeRequestID
        statusBarController?.showTransientStatusTooltip("正在识别二维码 / 条形码…")
        pinBarcodeTask = Task { [weak self, barcodeService] in
            guard let self else { return }
            defer {
                if self.pinBarcodeRequestID == requestID {
                    self.pinBarcodeTask = nil
                }
            }
            do {
                let payloads = try await barcodeService.detectBarcodes(in: image)
                guard !Task.isCancelled, pinBarcodeRequestID == requestID else { return }
                let merged = BarcodeService.formatClipboardText(from: payloads)
                if pasteboardService.writeString(merged) {
                    statusBarController?.showTransientStatusTooltip(
                        payloads.count > 1 ? "已识别 \(payloads.count) 个条码并复制" : "已识别并复制条码内容"
                    )
                    if let webURL = BarcodeService.webURL(from: payloads) {
                        promptToOpenBarcodeURL(webURL)
                    }
                } else {
                    showAlert(title: "复制失败", message: "写入剪贴板失败，请重试。")
                }
            } catch is CancellationError {
                return
            } catch BarcodeError.noBarcodeFound {
                guard !Task.isCancelled, pinBarcodeRequestID == requestID else { return }
                statusBarController?.showTransientStatusTooltip("未识别到二维码 / 条形码，剪贴板未修改")
            } catch {
                guard !Task.isCancelled, pinBarcodeRequestID == requestID else { return }
                showAlert(title: "条码识别失败", message: "无法识别该贴图中的二维码 / 条形码，请重试。")
            }
        }
    }

    func promptToOpenBarcodeURL(_ url: URL) {
        guard !isShowingModalAlert else {
            statusBarController?.showTransientStatusTooltip("已复制链接，可直接在浏览器粘贴打开")
            return
        }
        isShowingModalAlert = true
        defer { isShowingModalAlert = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "已复制链接"
        alert.informativeText = url.absoluteString
        alert.alertStyle = .informational
        alert.addButton(withTitle: "打开链接")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(url)
        }
    }
}
