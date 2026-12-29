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

@MainActor
struct ScrollExportUnificationTests {
    private func makeImage(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func makeRequest(initial: CGImage) -> ScrollCaptureRequest {
        makeScrollRequest(image: initial, screenScale: 2)
    }

    private func makeUniquePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("PinSnapTests.ScrollExport.\(UUID().uuidString)"))
    }

    private func startReadyCoordinator(
        image: CGImage,
        mock: MockScrollFrameSource,
        coordinator: ScrollCaptureCoordinator
    ) async -> Bool {
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        coordinator.start(request: makeRequest(initial: image), copyAsFileEnabled: true)
        guard await waitForScrollCondition({ mock.startCount == 1 }) else { return false }
        mock.emit(image)
        return await waitForScrollCondition { coordinator.phase == .ready }
    }

    @Test("Scroll capture save uses the multi-format panel and follows default format and naming template")
    func scrollSaveUsesMultiFormatPreferences() async throws {
        let initial = try unwrapScrollRequired(makeImage(width: 80, height: 60))
        let suiteName = "PinSnapTests.ScrollSavePrefs.\(UUID().uuidString)"
        let defaults = try unwrapScrollRequired(UserDefaults(suiteName: suiteName))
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

        let mock = MockScrollFrameSource()
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubExportCaptureService(),
            pasteboardService: PasteboardService(
                pasteboard: makeUniquePasteboard(),
                tempFileStore: TempScreenshotFileStore(
                    directoryURL: tempDir,
                    maxRetainedFiles: 2
                )
            ),
            pinManager: PinManager(),
            imageSaveService: service
        )
        coordinator.showsCaptureUI = false
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        mock.emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        coordinator.performExport(.savePNG)
        await coordinator.exportTask?.value

        #expect(panelContentTypes.contains("public.jpeg"))
        #expect(panelName == "Long_1.jpg")
        #expect(FileManager.default.fileExists(atPath: targetURL.path))
        #expect(!coordinator.isActive)
        coordinator.cancel()
    }

    @Test("Disabling setting during scroll capture file encoding skips pasteboard write and cleans temp files")
    func scrollFileCopyDisabledMidFlightDoesNotWritePasteboard() async throws {
        let initial = try unwrapScrollRequired(makeImage(width: 80, height: 60))
        let pasteboard = makeUniquePasteboard()
        pasteboard.setString("healthy-original", forType: .string)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollDisableCopy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gate = ScrollExportGateLatch()
        let producedURL = tempDir.appendingPathComponent("PinSnap-disabled.png")
        let mock = MockScrollFrameSource()
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubExportCaptureService(),
            pasteboardService: PasteboardService(
                pasteboard: pasteboard,
                tempFileStore: TempScreenshotFileStore(
                    directoryURL: tempDir,
                    maxRetainedFiles: 2
                )
            ),
            pinManager: PinManager()
        )
        coordinator.showsCaptureUI = false
        var writerStarted = false
        coordinator.temporaryPNGWriter = { _ in
            writerStarted = true
            await gate.waitUntilReleased()
            try? Data([7, 8, 9]).write(to: producedURL)
            return producedURL
        }

        #expect(await startReadyCoordinator(image: initial, mock: mock, coordinator: coordinator))
        coordinator.performExport(.copy)
        #expect(await waitForScrollCondition { writerStarted })
        coordinator.updateCopyAsFileEnabled(false)
        let exportTask = coordinator.exportTask
        await gate.release()
        await exportTask?.value

        #expect(pasteboard.string(forType: .string) == "healthy-original")
        #expect(!FileManager.default.fileExists(atPath: producedURL.path))
        coordinator.cancel()
    }

    @Test("Cancelling scroll capture file copy lands in finished with export and Continue restored")
    func scrollFileCopyCancelledLandsInFinished() async throws {
        let initial = try unwrapScrollRequired(makeImage(width: 80, height: 60))
        let pasteboard = makeUniquePasteboard()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollUI-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gate = ScrollExportGateLatch()
        let producedURL = tempDir.appendingPathComponent("PinSnap-cancelled.png")
        let mock = MockScrollFrameSource()
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubExportCaptureService(),
            pasteboardService: PasteboardService(
                pasteboard: pasteboard,
                tempFileStore: TempScreenshotFileStore(
                    directoryURL: tempDir,
                    maxRetainedFiles: 2
                )
            ),
            pinManager: PinManager()
        )
        coordinator.showsCaptureUI = true
        var writerStarted = false
        coordinator.temporaryPNGWriter = { _ in
            writerStarted = true
            await gate.waitUntilReleased()
            try? Data([1, 2, 3]).write(to: producedURL)
            return producedURL
        }

        #expect(await startReadyCoordinator(image: initial, mock: mock, coordinator: coordinator))
        coordinator.performExport(.copy)
        #expect(await waitForScrollCondition { writerStarted })
        coordinator.updateCopyAsFileEnabled(false)
        let exportTask = coordinator.exportTask
        await gate.release()
        await exportTask?.value

        #expect(coordinator.isActive)
        #expect(coordinator.phase == .finished)
        #expect(!coordinator.isExporting)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
        #expect(coordinator.previewPanel?.isContinueVisible == true)
        #expect(coordinator.previewPanel?.statusText != L10n.tr("scroll.status.rendering"))
        #expect(!FileManager.default.fileExists(atPath: producedURL.path))
        coordinator.cancel()
    }

    @Test("Pinning a scroll capture auto-saves to the default directory according to auto-save settings")
    func scrollPinTriggersAutoSave() async throws {
        let initial = try unwrapScrollRequired(makeImage(width: 80, height: 60))
        let suiteName = "PinSnapTests.ScrollAutoSave.\(UUID().uuidString)"
        let defaults = try unwrapScrollRequired(UserDefaults(suiteName: suiteName))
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
        let mock = MockScrollFrameSource()
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubExportCaptureService(),
            pasteboardService: PasteboardService(
                pasteboard: makeUniquePasteboard(),
                tempFileStore: TempScreenshotFileStore(
                    directoryURL: tempDir,
                    maxRetainedFiles: 2
                )
            ),
            pinManager: PinManager(),
            imageSaveService: service
        )
        coordinator.showsCaptureUI = false
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        mock.emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        coordinator.performExport(.pin)
        #expect(await waitForScrollCondition {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
            return files.contains { $0.hasPrefix("auto_") && $0.hasSuffix(".png") }
        })
        coordinator.pinManager.closeAll()
        coordinator.cancel()
    }

    @Test("One-click Copy works from capturing without Done; Done then cancelled Save stays in finished")
    func oneClickFromCapturingAndDoneThenSaveCancel() async throws {
        let initial = makeImage(width: 80, height: 60)
        let pasteboard = makeUniquePasteboard()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapOneClick-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
        let pasteboardService = PasteboardService(pasteboard: pasteboard, tempFileStore: store)

        let baseImage = try unwrapScrollRequired(initial)
        let mock1 = MockScrollFrameSource()
        let c1 = ScrollCaptureCoordinator(
            screenCaptureService: StubExportCaptureService(),
            pasteboardService: pasteboardService,
            pinManager: PinManager(),
            imageSaveService: ImageSaveService()
        )
        c1.showsCaptureUI = false
        c1.primaryFrameSourceFactory = { _, _ in mock1 }
        let req1 = makeScrollRequest(image: baseImage, screenScale: 2)
        c1.start(request: req1, copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock1.startCount == 1 })
        try mock1.emit(req1.initialCroppedImage ?? unwrapScrollRequired(initial))
        #expect(await waitForScrollCondition { c1.phase == .ready })
        // Simulate capturing status while still allowing one-click Copy (no Done needed).
        c1.performExport(.copy)
        #expect(await waitForScrollCondition { !c1.isActive })
        #expect(!(pasteboard.types ?? []).isEmpty)

        let mock2 = MockScrollFrameSource()
        let c2 = ScrollCaptureCoordinator(
            screenCaptureService: StubExportCaptureService(),
            pasteboardService: pasteboardService,
            pinManager: PinManager(),
            imageSaveService: ImageSaveService()
        )
        c2.showsCaptureUI = false
        c2.primaryFrameSourceFactory = { _, _ in mock2 }
        c2.savePNGHandler = { _ in .cancelled }
        let req2 = makeScrollRequest(image: baseImage, screenScale: 2)
        c2.start(request: req2, copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock2.startCount == 1 })
        try mock2.emit(req2.initialCroppedImage ?? unwrapScrollRequired(initial))
        #expect(await waitForScrollCondition { c2.phase == .ready })
        c2.doneCapture()
        await c2.doneTask?.value
        #expect(c2.phase == .finished)
        c2.performExport(.savePNG)
        await c2.exportTask?.value
        #expect(c2.isActive && c2.phase == .finished)
        #expect(c2.previewPanel?.isContinueVisible != false)
        c2.cancel()
    }
}

private actor StubExportCaptureService: ScreenCapturing {
    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        throw NSError(domain: "StubExportCaptureService", code: 1)
    }
}
