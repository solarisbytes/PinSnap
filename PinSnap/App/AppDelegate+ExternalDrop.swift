import AppKit

extension AppDelegate {
    func handleExternalImageDrop(urls: [URL], replacing target: PinItem?) {
        let limited = Array(urls.prefix(PasteboardService.maxExternalDropFiles))
        let truncated = urls.count > PasteboardService.maxExternalDropFiles
        Task { [weak self] in
            guard let self else { return }
            var loadedCount = 0
            var didOpenSourceFile = false
            var lastError: String?
            for (index, url) in limited.enumerated() {
                if target == nil, CodeCardFileLoader.isSupportedSourceFile(url) {
                    if !didOpenSourceFile, await openCodeCard(fromFileURL: url) {
                        didOpenSourceFile = true
                        loadedCount += 1
                    }
                    continue
                }
                let result = await PasteboardService.decodeExternalImageFile(at: url)
                if let image = result.image {
                    guard let screen = target?.window.screen ?? activeMouseScreen() else { continue }
                    if index == 0, let target, pinManager.items.contains(where: { $0.id == target.id }) {
                        pinManager.replaceContent(of: target, with: .image(image), on: screen)
                    } else {
                        pinManager.addClipboardPin(payload: .image(image), on: screen)
                    }
                    loadedCount += 1
                } else {
                    lastError = result.failureMessage
                }
            }
            if truncated {
                statusBarController?.showTransientStatusTooltip(
                    L10n.format("externalDrop.limitReached", PasteboardService.maxExternalDropFiles)
                )
            } else if loadedCount == 0, let lastError {
                statusBarController?.showTransientStatusTooltip(lastError)
            }
        }
    }
}
