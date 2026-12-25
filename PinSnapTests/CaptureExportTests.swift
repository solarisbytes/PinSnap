import AppKit
@testable import PinSnap
import Testing

private actor GateLatch {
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

private actor StaticFullScreenCapture: ScreenCapturing {
    private(set) var callCount = 0
    private let image: CGImage

    init(image: CGImage) { self.image = image }

    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        callCount += 1
        return image
    }
}

@MainActor
struct CaptureExportTests {
    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    private func makeSelectionView() throws -> SelectionView {
        let view = try SelectionView(
            image: makeImage(width: 600, height: 400),
            screenSize: CGSize(width: 300, height: 200),
            magnifierEnabled: false
        )
        view.selectionRect = CGRect(x: 20, y: 20, width: 40, height: 30)
        return view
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

    private func makeCoordinator(
        service: ScreenCapturing,
        pasteboard: NSPasteboard,
        tempDir: URL
    ) -> ScrollCaptureCoordinator {
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: PasteboardService(pasteboard: pasteboard, tempFileStore: store),
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        coordinator.showsCaptureUI = false
        return coordinator
    }

    private func makeUniquePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("PinSnapTests.Fix.\(UUID().uuidString)"))
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await !condition() {
            if ContinuousClock.now >= deadline { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test(
        "Copy as file does not overwrite pasteboard on cancel and cleans temporary PNG"
    )
    func cancelDuringAsyncCopyDoesNotTouchPasteboard() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let pasteboard = makeUniquePasteboard()
        pasteboard.setString("healthy-original-text", forType: .string)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapM1Test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gate = GateLatch()
        final class ProgressFlag {
            var started = false
            var finished = false
        }
        let flag = ProgressFlag()
        let producedURL = tempDir.appendingPathComponent("cancelled.png")

        let coordinator = makeCoordinator(
            service: StaticFullScreenCapture(image: initial),
            pasteboard: pasteboard,
            tempDir: tempDir
        )
        coordinator.temporaryPNGWriter = { _ in
            flag.started = true
            await gate.waitUntilReleased()
            try? Data([1, 2, 3]).write(to: producedURL)
            flag.finished = true
            return producedURL
        }

        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: true)
        coordinator.performExport(.copy)
        await waitUntil { flag.started }
        #expect(flag.started)

        let exportTask = coordinator.exportTask
        coordinator.cancel()
        #expect(!coordinator.isActive)
        await gate.release()
        await exportTask?.value
        #expect(flag.finished)

        #expect(pasteboard.string(forType: .string) == "healthy-original-text")
        #expect(!FileManager.default.fileExists(atPath: producedURL.path))
    }

    @Test("Scroll capture copy as file does not overwrite newer pasteboard content updated during encoding")
    func scrollFileCopyDoesNotOverwriteNewerPasteboard() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let pasteboard = makeUniquePasteboard()
        pasteboard.setString("before-copy", forType: .string)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapLongStale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gate = GateLatch()
        let producedURL = tempDir.appendingPathComponent("long.png")
        var simulatedChangeCount = 200
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
        let pasteboardService = PasteboardService(
            pasteboard: pasteboard,
            tempFileStore: store,
            changeCountProvider: { simulatedChangeCount }
        )
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StaticFullScreenCapture(image: initial),
            pasteboardService: pasteboardService,
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        coordinator.showsCaptureUI = false
        var writerStarted = false
        var errors: [String] = []
        coordinator.onError = { errors.append($0) }
        coordinator.temporaryPNGWriter = { _ in
            writerStarted = true
            await gate.waitUntilReleased()
            try? Data([4, 5, 6]).write(to: producedURL)
            return producedURL
        }

        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: true)
        coordinator.performExport(.copy)
        await waitUntil { writerStarted }
        pasteboard.setString("newer-external-text", forType: .string)
        simulatedChangeCount += 1
        let exportTask = coordinator.exportTask
        await gate.release()
        await exportTask?.value

        #expect(pasteboard.string(forType: .string) == "newer-external-text")
        #expect(!FileManager.default.fileExists(atPath: producedURL.path))
        #expect(errors.contains { $0.contains(L10n.tr("scroll.fileCopy.superseded")) })
        coordinator.cancel()
    }

    @Test("Save cancellation and failure both resume the sampling loop without leaving a permanent paused state")
    func saveCancelAndFailureResumeSampling() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let service = StaticFullScreenCapture(image: initial)
        let tempDir = FileManager.default.temporaryDirectory

        let cancelCoordinator = makeCoordinator(
            service: service,
            pasteboard: makeUniquePasteboard(),
            tempDir: tempDir
        )
        cancelCoordinator.savePNGHandler = { _ in .cancelled }
        cancelCoordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: false)
        cancelCoordinator.performExport(.savePNG)
        await waitUntil { !cancelCoordinator.isExporting && !cancelCoordinator.isPaused }
        #expect(cancelCoordinator.isActive)
        #expect(!cancelCoordinator.isPaused)

        let callsAtResume = await service.callCount
        await waitUntil { await service.callCount > callsAtResume }
        #expect(await service.callCount > callsAtResume)
        cancelCoordinator.cancel()

        let failCoordinator = makeCoordinator(
            service: service,
            pasteboard: makeUniquePasteboard(),
            tempDir: tempDir
        )
        failCoordinator.savePNGHandler = { _ in .failed("simulated disk write failure") }
        var errors: [String] = []
        failCoordinator.onError = { errors.append($0) }
        failCoordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: false)
        failCoordinator.performExport(.savePNG)
        await waitUntil { !failCoordinator.isExporting && !failCoordinator.isPaused }
        #expect(failCoordinator.isActive)
        #expect(!failCoordinator.isPaused)
        #expect(errors.contains("simulated disk write failure"))
        failCoordinator.cancel()
    }

    @Test(
        "Inline confirmation uses real buttons without modal; tiered Esc closes only confirmation"
    )
    func inlineConfirmationButtonActionsAndEscapeGrading() throws {
        let view = try makeSelectionView()
        view.toolbarView.isHidden = false
        var confirmCount = 0
        var cancelCount = 0
        var sessionCancelled = false
        view.onCancel = { sessionCancelled = true }

        view.showInlineConfirmation(
            message: "Confirm continue?",
            confirmTitle: "Continue Scrolling Capture",
            cancelTitle: "Back to Edit",
            onConfirm: { confirmCount += 1 },
            onCancel: { cancelCount += 1 }
        )
        #expect(view.isShowingInlineConfirmation)
        #expect(view.toolbarView.isHidden)
        #expect(view.window == nil)

        let buttons = view.inlineConfirmBar?.subviews.compactMap { $0 as? NSButton } ?? []
        let confirmButton = try #require(buttons.first { $0.title == "Continue Scrolling Capture" })
        confirmButton.performClick(nil)
        #expect(confirmCount == 1)
        #expect(cancelCount == 0)
        #expect(!view.isShowingInlineConfirmation)
        #expect(!view.toolbarView.isHidden)

        view.showInlineConfirmation(
            message: "Confirm again?",
            confirmTitle: "Continue Scrolling Capture",
            cancelTitle: "Back to Edit",
            onConfirm: { confirmCount += 1 },
            onCancel: { cancelCount += 1 }
        )
        view.handleEscapeKey()
        #expect(cancelCount == 1)
        #expect(confirmCount == 1)
        #expect(!view.isShowingInlineConfirmation)
        #expect(!sessionCancelled)
    }

    @Test("F3/finish export commits uncommitted inline exact size without affecting non-editing paths")
    func finishExportCommitsPendingExactSize() throws {
        let session = try CaptureSession(
            screenFrame: CGRect(x: -100, y: 0, width: 300, height: 200),
            image: makeImage(width: 600, height: 400),
            magnifierEnabled: false
        )
        session.selectionView.selectionRect = CGRect(x: 20, y: 20, width: 40, height: 30)
        session.selectionView.beginExactSizeInput()
        session.selectionView.exactSizeWidthField?.stringValue = "100"
        session.selectionView.exactSizeHeightField?.stringValue = "60"

        var exportedRect: CGRect?
        session.onFinish = { session, _ in exportedRect = session.selectionView.selectionRect }
        session.finish(reason: .pin)

        #expect(session.isFinished)
        #expect(!session.selectionView.isEditingExactSize)
        let rect = try #require(exportedRect)
        #expect(abs(rect.width - 50) < 0.01)
        #expect(abs(rect.height - 30) < 0.01)
        #expect(session.overlayWindow.isVisible == false)
    }

    @Test("After display disconnect, pin frames clamp to the current valid screens so pins stay visible")
    func pinFrameClampsToFallbackVisibleScreen() {
        let fallbackVisible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let staleVisible = CGRect(x: -2200, y: 100, width: 1000, height: 800)
        let frame = PinGeometry.pinFrame(
            pixelSize: CGSize(width: 2000, height: 12000),
            scale: 2,
            targetVisibleFrame: staleVisible,
            allVisibleFrames: [fallbackVisible]
        )
        #expect(frame.minX >= fallbackVisible.minX)
        #expect(frame.maxX <= fallbackVisible.maxX)
        #expect(frame.minY >= fallbackVisible.minY)
        #expect(frame.maxY <= fallbackVisible.maxY)
        #expect(!fallbackVisible.intersection(frame).isNull)
    }

    @Test("Region capture coordinate conversion and temporary file deletion boundaries follow the contract")
    func regionRectAndTempFileRemovalBoundaries() async throws {
        let sourceRect = CoordinateConverter.displayLocalTopLeftRect(
            fromLocalAppKit: CGRect(x: 30, y: 20, width: 80, height: 40),
            screenSize: CGSize(width: 300, height: 200)
        )
        #expect(sourceRect == CGRect(x: 30, y: 140, width: 80, height: 40))

        let full = try makeImage(width: 600, height: 400)
        let mock = StaticFullScreenCapture(image: full)
        let cropped = try await mock.captureRegion(
            displayID: 1,
            localSelectionRect: CGRect(x: 30, y: 20, width: 80, height: 40),
            screenSize: CGSize(width: 300, height: 200),
            screenPixelSize: CGSize(width: 600, height: 400),
            excludingWindowNumbers: []
        )
        #expect(cropped.width == 160)
        #expect(cropped.height == 80)

        let store = try TempScreenshotFileStore(directoryURL: makeTempDir(), maxRetainedFiles: 3)
        let inside = store.directoryURL.appendingPathComponent("ok.png")
        try Data([1]).write(to: inside)
        let outside = try makeTempDir().appendingPathComponent("keep.png")
        try Data([1]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside.deletingLastPathComponent()) }

        store.removeTemporaryPNG(at: outside)
        #expect(FileManager.default.fileExists(atPath: outside.path))
        store.removeTemporaryPNG(at: inside)
        #expect(!FileManager.default.fileExists(atPath: inside.path))
        try? FileManager.default.removeItem(at: store.directoryURL)
    }
}

private extension CaptureExportTests {
    func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapTempGuard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
