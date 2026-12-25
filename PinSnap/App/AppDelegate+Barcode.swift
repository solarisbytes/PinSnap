import AppKit

extension AppDelegate {
    func runPinOCR(on image: CGImage) {
        pinOCRTask?.cancel()
        pinOCRRequestID &+= 1
        let requestID = pinOCRRequestID
        statusBarController?.showTransientStatusTooltip(L10n.tr("pin.ocr.progress"))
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
                    statusBarController?.showTransientStatusTooltip(L10n.tr("pin.ocr.copied"))
                } else {
                    showAlert(title: L10n.tr("common.copyFailedTitle"), message: L10n.tr("common.clipboardWriteFailed"))
                }
            } catch is CancellationError {
                return
            } catch OCRError.noTextFound {
                guard !Task.isCancelled, pinOCRRequestID == requestID else { return }
                statusBarController?.showTransientStatusTooltip(L10n.tr("pin.ocr.none"))
            } catch {
                guard !Task.isCancelled, pinOCRRequestID == requestID else { return }
                showAlert(title: L10n.tr("common.ocrFailedTitle"), message: L10n.tr("common.ocrFailedDetail"))
            }
        }
    }

    func runPinBarcode(on image: CGImage) {
        pinBarcodeTask?.cancel()
        pinBarcodeRequestID &+= 1
        let requestID = pinBarcodeRequestID
        statusBarController?.showTransientStatusTooltip(L10n.tr("pin.barcode.progress"))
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
                        payloads.count > 1 ? L10n.format("common.barcodeMultiple", payloads.count) : L10n
                            .tr("common.barcodeSingle")
                    )
                    if let webURL = BarcodeService.webURL(from: payloads) {
                        promptToOpenBarcodeURL(webURL)
                    }
                } else {
                    showAlert(title: L10n.tr("common.copyFailedTitle"), message: L10n.tr("common.clipboardWriteFailed"))
                }
            } catch is CancellationError {
                return
            } catch BarcodeError.noBarcodeFound {
                guard !Task.isCancelled, pinBarcodeRequestID == requestID else { return }
                statusBarController?.showTransientStatusTooltip(L10n.tr("common.barcodeNone"))
            } catch {
                guard !Task.isCancelled, pinBarcodeRequestID == requestID else { return }
                showAlert(title: L10n.tr("common.barcodeFailedTitle"), message: L10n.tr("common.barcodeFailedDetail"))
            }
        }
    }

    func promptToOpenBarcodeURL(_ url: URL) {
        guard !isShowingModalAlert else {
            statusBarController?.showTransientStatusTooltip(L10n.tr("pin.barcode.copiedLinkTip"))
            return
        }
        isShowingModalAlert = true
        defer { isShowingModalAlert = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.tr("pin.barcode.copiedLinkTitle")
        alert.informativeText = url.absoluteString
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.tr("pin.barcode.openLink"))
        alert.addButton(withTitle: L10n.tr("common.cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(url)
        }
    }
}
