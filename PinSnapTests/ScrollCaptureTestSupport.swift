import AppKit
import Foundation
@testable import PinSnap
import Testing

struct ScrollTestPasteboardBundle {
    let service: PasteboardService
    let pasteboard: NSPasteboard
    let store: TempScreenshotFileStore
}

@MainActor
struct IsolatedScrollImageSaveContext {
    let service: ImageSaveService
    private let defaults: UserDefaults
    private let suiteName: String

    init() throws {
        suiteName = "PinSnapTests.ScrollImageSave.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suiteName))
        let store = SavePreferencesStore(defaults: defaults)
        var prefs = SavePreferences.default
        prefs.autoSaveEnabled = false
        store.save(prefs)
        service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@MainActor
extension ScrollCaptureCoordinatorTests {
    func makeIsolatedImageSaveService() throws -> IsolatedScrollImageSaveContext {
        try IsolatedScrollImageSaveContext()
    }

    func makePasteboardService() -> ScrollTestPasteboardBundle {
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.Scroll.\(UUID().uuidString)"))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollTest-\(UUID().uuidString)", isDirectory: true)
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
        return ScrollTestPasteboardBundle(
            service: PasteboardService(pasteboard: pasteboard, tempFileStore: store),
            pasteboard: pasteboard,
            store: store
        )
    }
}
