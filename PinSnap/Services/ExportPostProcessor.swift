import AppKit
import CoreGraphics

/// Unified post-export auto-save processing shared by screenshots, pins, code cards, and scroll captures.
@MainActor
final class ExportPostProcessor {
    private let imageSaveService: ImageSaveService
    private var autoSaveTasks: [UUID: Task<Void, Never>] = [:]

    init(imageSaveService: ImageSaveService) {
        self.imageSaveService = imageSaveService
    }

    func cancelAllAutoSaves() {
        for task in autoSaveTasks.values { task.cancel() }
        autoSaveTasks.removeAll()
    }

    private func track(
        _ operation: @escaping @MainActor () async -> QuickSaveResult?,
        completion: @escaping @MainActor (QuickSaveResult) -> Void
    ) {
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer { self?.autoSaveTasks.removeValue(forKey: id) }
            guard let result = await operation(), !Task.isCancelled else { return }
            completion(result)
        }
        autoSaveTasks[id] = task
    }

    func autoSaveIfNeeded(
        _ image: CGImage,
        skip: Bool = NSEvent.modifierFlags.contains(.option),
        completion: @escaping @MainActor (QuickSaveResult) -> Void
    ) {
        guard !skip, imageSaveService.savePreferencesStore.load().autoSaveEnabled else { return }
        track({ [imageSaveService] in
            await imageSaveService.autoSaveIfEnabledAsync(image, skip: skip)
        }, completion: completion)
    }

    func autoSaveIfNeeded(
        source: CaptureExportSourceSnapshot,
        skip: Bool = NSEvent.modifierFlags.contains(.option),
        completion: @escaping @MainActor (QuickSaveResult) -> Void
    ) {
        guard !skip, imageSaveService.savePreferencesStore.load().autoSaveEnabled else { return }
        track({ [imageSaveService] in
            await imageSaveService.autoSaveIfEnabledAsync(source: source, skip: skip)
        }, completion: completion)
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
