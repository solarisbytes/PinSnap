import AppKit
import CoreGraphics

/// 统一导出后的自动保存后处理，供截图、贴图、代码卡片与长截图共用。
@MainActor
final class ExportPostProcessor {
    private let imageSaveService: ImageSaveService

    init(imageSaveService: ImageSaveService) {
        self.imageSaveService = imageSaveService
    }

    func autoSaveIfNeeded(
        _ image: CGImage,
        skip: Bool = NSEvent.modifierFlags.contains(.option),
        completion: @escaping @MainActor (QuickSaveResult) -> Void
    ) {
        guard !skip, imageSaveService.savePreferencesStore.load().autoSaveEnabled else { return }
        Task { [imageSaveService] in
            guard let result = await imageSaveService.autoSaveIfEnabledAsync(image, skip: skip) else { return }
            completion(result)
        }
    }

    static func statusMessage(for result: QuickSaveResult) -> String {
        switch result {
        case let .saved(url):
            L10n.format("save.autoSaved", url.lastPathComponent)
        case let .needsDirectorySelection(message), let .failed(message):
            message
        }
    }
}
