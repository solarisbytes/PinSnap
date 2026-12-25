import AppKit
import CoreGraphics

/// Unified post-export auto-save processing shared by screenshots, pins, code cards, and scroll captures.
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
