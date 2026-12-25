import AppKit
import CoreGraphics
@testable import PinSnap
import Testing

private actor ScrollExportGateLatch {
    private var released = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func release() {
        released = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }

    func waitUntilReleased() async {
        if released { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }
}

private actor ScrollExportCapture: ScreenCapturing {
    private let image: CGImage
    init(image: CGImage) { self.image = image }

    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        image
    }
}

@MainActor
struct ScrollExportUnificationTests {
    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    private func makeRequest(initial: CGImage) -> ScrollCaptureRequest {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        return ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            visibleFrame: frame,
            screenScale: 2,
            localSelectionRect: CGRect(x: 20, y: 20, width: 40, height: 30),
            globalSelectionRect: CGRect(x: 20, y: 20, width: 40, height: 30),
            initialCroppedImage: initial,
            exportStyle: .none
        )
    }

    private func makeUniquePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("PinSnapTests.ScrollExport.\(UUID().uuidString)"))
    }

    private func makeCoordinator(
        image: CGImage,
        pasteboard: NSPasteboard,
        tempDir: URL,
        showsCaptureUI: Bool = false
    ) -> ScrollCaptureCoordinator {
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: ScrollExportCapture(image: image),
            pasteboardService: PasteboardService(pasteboard: pasteboard, tempFileStore: store),
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        coordinator.showsCaptureUI = showsCaptureUI
        return coordinator
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await !condition() {
            if ContinuousClock.now >= deadline { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test("Scroll capture save uses the multi-format panel and follows default format and naming template")
    func scrollSaveUsesMultiFormatPreferences() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let suiteName = "PinSnapTests.ScrollSavePrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefsStore = SavePreferencesStore(defaults: defaults)
        var prefs = SavePreferences.default
        prefs.defaultFormat = .jpeg
        prefs.compressionQuality = 0.75
        prefs.fileNameTemplate = "Long_{counter}"
        prefs.autoSaveEnabled = false
        prefsStore.save(prefs)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollSaveFormat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = ImageSaveService(defaults: defaults, savePreferencesStore: prefsStore)
        var panelContentTypes: [String] = []
        var panelName: String?
        let targetURL = tempDir.appendingPathComponent("Long_1.jpg")
        service.panelRunner = { panel, completion in
            panelContentTypes = panel.allowedContentTypes.map(\.identifier)
            panelName = panel.nameFieldStringValue
            completion(targetURL)
        }

        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: ScrollExportCapture(image: initial),
            pasteboardService: PasteboardService(
                pasteboard: makeUniquePasteboard(),
                tempFileStore: TempScreenshotFileStore(
                    directoryURL: tempDir.appendingPathComponent("clip", isDirectory: true),
                    maxRetainedFiles: 2
                )
            ),
            pinManager: PinManager(),
            imageSaveService: service,
            pollInterval: .milliseconds(10)
        )
        coordinator.showsCaptureUI = false
        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: false)
        coordinator.performExport(.savePNG)
        await coordinator.exportTask?.value

        #expect(panelContentTypes.contains("public.jpeg"))
        #expect(panelName == "Long_1.jpg")
        #expect(FileManager.default.fileExists(atPath: targetURL.path))
        #expect(!coordinator.isActive)
        coordinator.cancel()
    }

    @Test(
        "Disabling setting during scroll capture file encoding skips pasteboard write and cleans temp files"
    )
    func scrollFileCopyDisabledMidFlightDoesNotWritePasteboard() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let pasteboard = makeUniquePasteboard()
        pasteboard.setString("healthy-original", forType: .string)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollDisableCopy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gate = ScrollExportGateLatch()
        let producedURL = tempDir.appendingPathComponent("disabled.png")
        let coordinator = makeCoordinator(
            image: initial,
            pasteboard: pasteboard,
            tempDir: tempDir
        )
        var writerStarted = false
        coordinator.temporaryPNGWriter = { _ in
            writerStarted = true
            await gate.waitUntilReleased()
            try? Data([7, 8, 9]).write(to: producedURL)
            return producedURL
        }

        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: true)
        coordinator.performExport(.copy)
        await waitUntil { writerStarted }
        coordinator.updateCopyAsFileEnabled(false)
        let exportTask = coordinator.exportTask
        await gate.release()
        await exportTask?.value

        #expect(pasteboard.string(forType: .string) == "healthy-original")
        #expect(!FileManager.default.fileExists(atPath: producedURL.path))
        coordinator.cancel()
    }

    @Test("Cancelling scroll capture file copy restores the export button and state")
    func scrollFileCopyCancelledRestoresExportUI() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let pasteboard = makeUniquePasteboard()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollUI-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gate = ScrollExportGateLatch()
        let producedURL = tempDir.appendingPathComponent("cancelled.png")
        let coordinator = makeCoordinator(
            image: initial,
            pasteboard: pasteboard,
            tempDir: tempDir,
            showsCaptureUI: true
        )
        var writerStarted = false
        coordinator.temporaryPNGWriter = { _ in
            writerStarted = true
            await gate.waitUntilReleased()
            try? Data([1, 2, 3]).write(to: producedURL)
            return producedURL
        }

        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: true)
        coordinator.performExport(.copy)
        await waitUntil { writerStarted }
        #expect(coordinator.isExporting)

        coordinator.updateCopyAsFileEnabled(false)
        let exportTask = coordinator.exportTask
        await gate.release()
        await exportTask?.value

        #expect(coordinator.isActive)
        #expect(!coordinator.isExporting)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
        #expect(coordinator.previewPanel?.statusText != L10n.tr("scroll.status.rendering"))
        #expect(!FileManager.default.fileExists(atPath: producedURL.path))
        coordinator.cancel()
    }

    @Test("Pinning a scroll capture auto-saves to the default directory according to auto-save settings")
    func scrollPinTriggersAutoSave() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let suiteName = "PinSnapTests.ScrollAutoSave.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollAutoSave-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let prefsStore = SavePreferencesStore(
            defaults: defaults,
            bookmarkCreator: { _ in Data("bookmark".utf8) },
            bookmarkResolver: { _ in (tempDir, false) },
            accessStarter: { _ in true },
            accessStopper: { _ in }
        )
        try prefsStore.saveDefaultDirectoryBookmark(for: tempDir)
        var prefs = SavePreferences.default
        prefs.autoSaveEnabled = true
        prefs.defaultFormat = .png
        prefs.fileNameTemplate = "auto_{counter}"
        prefsStore.save(prefs)
        let service = ImageSaveService(defaults: defaults, savePreferencesStore: prefsStore)
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: ScrollExportCapture(image: initial),
            pasteboardService: PasteboardService(
                pasteboard: makeUniquePasteboard(),
                tempFileStore: TempScreenshotFileStore(
                    directoryURL: tempDir.appendingPathComponent("clip", isDirectory: true),
                    maxRetainedFiles: 2
                )
            ),
            pinManager: PinManager(),
            imageSaveService: service,
            pollInterval: .milliseconds(10)
        )
        coordinator.showsCaptureUI = false
        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: false)
        coordinator.performExport(.pin)
        await waitUntil {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
            return files.contains { $0.hasPrefix("auto_") && $0.hasSuffix(".png") }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
        #expect(files.contains { $0.hasPrefix("auto_") && $0.hasSuffix(".png") })
        coordinator.cancel()
    }
}
