import AppKit
@testable import PinSnap
import Testing

@MainActor
extension CaptureExportTests {
    private func startReadyScroll(
        coordinator: ScrollCaptureCoordinator,
        initial: CGImage,
        mock: MockScrollFrameSource,
        copyAsFileEnabled: Bool
    ) async -> Bool {
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        coordinator.start(request: makeRequest(initial: initial), copyAsFileEnabled: copyAsFileEnabled)
        guard await waitForScrollCondition({ mock.startCount == 1 }) else { return false }
        mock.emit(initial)
        return await waitForScrollCondition { coordinator.phase == .ready }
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
        let producedURL = tempDir.appendingPathComponent("PinSnap-cancelled.png")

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

        let mock = MockScrollFrameSource()
        let startedReady = await startReadyScroll(
            coordinator: coordinator,
            initial: initial,
            mock: mock,
            copyAsFileEnabled: true
        )
        #expect(startedReady)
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
        let producedURL = tempDir.appendingPathComponent("PinSnap-long.png")
        var simulatedChangeCount = 200
        let pasteboardService = PasteboardService(
            pasteboard: pasteboard,
            tempFileStore: TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3),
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

        let mock = MockScrollFrameSource()
        let startedReady = await startReadyScroll(
            coordinator: coordinator,
            initial: initial,
            mock: mock,
            copyAsFileEnabled: true
        )
        #expect(startedReady)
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

    @Test("Save cancellation and failure land in resumable finished without auto-restarting sampling")
    func saveCancelAndFailureLandInFinished() async throws {
        let initial = try makeImage(width: 80, height: 60)
        let service = StaticFullScreenCapture(image: initial)
        let tempDir = FileManager.default.temporaryDirectory
        let cancelMock = MockScrollFrameSource()
        let cancelCoordinator = makeCoordinator(
            service: service,
            pasteboard: makeUniquePasteboard(),
            tempDir: tempDir
        )
        cancelCoordinator.savePNGHandler = { _ in .cancelled }
        let readyForCancel = await startReadyScroll(
            coordinator: cancelCoordinator,
            initial: initial,
            mock: cancelMock,
            copyAsFileEnabled: false
        )
        #expect(readyForCancel)
        cancelCoordinator.performExport(.savePNG)
        await cancelCoordinator.exportTask?.value
        #expect(cancelCoordinator.isActive)
        #expect(cancelCoordinator.phase == .finished)
        #expect(cancelCoordinator.isPaused && !cancelCoordinator.isExporting)
        #expect(cancelMock.startCount == 1)
        // Explicit Continue restarts the stream rather than automatic save recovery.
        cancelCoordinator.continueCapture()
        #expect(await waitForScrollCondition { cancelMock.startCount >= 2 })
        cancelCoordinator.cancel()

        let failMock = MockScrollFrameSource()
        let failCoordinator = makeCoordinator(
            service: service,
            pasteboard: makeUniquePasteboard(),
            tempDir: tempDir
        )
        failCoordinator.savePNGHandler = { _ in .failed("simulated disk write failure") }
        var errors: [String] = []
        failCoordinator.onError = { errors.append($0) }
        let readyForFail = await startReadyScroll(
            coordinator: failCoordinator,
            initial: initial,
            mock: failMock,
            copyAsFileEnabled: false
        )
        #expect(readyForFail)
        failCoordinator.performExport(.savePNG)
        await failCoordinator.exportTask?.value
        #expect(failCoordinator.isActive)
        #expect(failCoordinator.phase == .finished)
        #expect(!failCoordinator.isExporting)
        #expect(errors.contains("simulated disk write failure"))
        #expect(failMock.startCount == 1)
        failCoordinator.cancel()
    }
}
