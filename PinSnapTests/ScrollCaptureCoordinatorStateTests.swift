import AppKit
import CoreVideo
@testable import PinSnap
import ScreenCaptureKit
import Testing

@MainActor
extension ScrollCaptureCoordinatorTests {
    @Test("Done enters finished without closing panel; Continue restarts stream and rebases on next complete frame")
    func doneThenContinueFlow() async throws {
        let width = 120
        let height = 160
        let doc = makeScrollDocumentPixels(width: width, height: 1000)
        let frames = try [0, 40, 300, 330].map { start in
            try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc,
                docWidth: width,
                startY: start,
                frameHeight: height
            ))
        }
        let f0 = frames[0], f1 = frames[1], afterPause = frames[2], afterPauseNext = frames[3]
        let mocks = SourceBox()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.primaryFrameSourceFactory = { _, _ in
            let mock = MockScrollFrameSource()
            mocks.items.append(mock)
            return mock
        }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: f0), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mocks.items.count == 1 && mocks.items[0].startCount == 1 })
        mocks.items[0].emit(f0)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        mocks.items[0].emit(f1)
        #expect(await waitForScrollCondition { coordinator.lastStitchedHeight == 200 })

        coordinator.doneCapture()
        await coordinator.doneTask?.value
        #expect(coordinator.phase == .finished)
        #expect(coordinator.isActive)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
        #expect(coordinator.previewPanel?.isContinueVisible == true)
        #expect(coordinator.activeSource == nil)

        coordinator.continueCapture()
        #expect(coordinator.phase == .ready)
        #expect(await waitForScrollCondition { mocks.items.count >= 2 && mocks.items[1].startCount == 1 })
        // Frame at doc 300 after pause rebases reference without appending the skipped 200px gap.
        mocks.items[1].emit(afterPause)
        #expect(await waitForScrollCondition { coordinator.lastStitchedHeight == 200 && coordinator.phase == .ready })
        mocks.items[1].emit(afterPauseNext)
        #expect(await waitForScrollCondition { coordinator.lastStitchedHeight == 230 })
    }

    @Test("Late frames from pre-Continue stream are dropped after rapid source replacement")
    func lateCallbacksAfterContinueIgnored() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let scrolled = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160, startY: 80))
        let box = SourceBox()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.primaryFrameSourceFactory = { _, _ in
            let mock = MockScrollFrameSource()
            box.items.append(mock)
            return mock
        }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { box.items.count == 1 && box.items[0].startCount == 1 })
        box.items[0].emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })

        coordinator.doneCapture()
        await coordinator.doneTask?.value
        coordinator.continueCapture()
        #expect(await waitForScrollCondition { box.items.count >= 2 && box.items[1].startCount == 1 })

        // Old source (items[0]) emits late frame after stop and after new source started.
        box.items[0].emit(scrolled)
        #expect(coordinator.lastStitchedHeight == 160)
    }

    @Test(
        "Permission denial at start transitions directly to interrupted without polling fallback and notifies recheck"
    )
    func permissionDeniedDoesNotFallbackAndCallsRecheck() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let userDeclined = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
        let mock = MockScrollFrameSource()
        mock.startError = userDeclined
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        var fallbackUsed = false
        var permissionCallbacks = 0
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        coordinator.fallbackFrameSourceFactory = { _, _ in
            fallbackUsed = true
            return MockScrollFrameSource()
        }
        coordinator.onPermissionRevoked = { permissionCallbacks += 1 }
        coordinator.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)

        #expect(await waitForScrollCondition { coordinator.phase == .interrupted(.permissionRevoked) })
        #expect(!fallbackUsed)
        #expect(permissionCallbacks == 1)
        #expect(coordinator.previewPanel?.isPermissionRecheckVisible == true)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == false)
        #expect(coordinator.previewPanel?.isContinueVisible == false)
        coordinator.cancel()
    }

    @Test("Missing display at start does not fall back to polling; non-permission stream error falls back explicitly")
    func displayNotFoundVsStreamSetupFallback() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }

        // Missing display -> interrupted without polling.
        let missingDisplayMock = MockScrollFrameSource()
        missingDisplayMock.startError = ScreenCaptureError.displayNotFound
        let c1 = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        var c1Fallback = false
        c1.primaryFrameSourceFactory = { _, _ in missingDisplayMock }
        c1.fallbackFrameSourceFactory = { _, _ in
            c1Fallback = true
            return MockScrollFrameSource()
        }
        c1.showsCaptureUI = false
        c1.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { c1.phase == .interrupted(.displayUnavailable) })
        #expect(!c1Fallback)
        c1.cancel()

        // Generic stream setup error -> logged polling fallback delivers frames via ScrollFrameSource contract.
        let failingMock = MockScrollFrameSource()
        failingMock.startError = NSError(domain: "PinSnapTests.StreamSetup", code: 42)
        let pollingMock = MockScrollFrameSource()
        let c2 = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        c2.primaryFrameSourceFactory = { _, _ in failingMock }
        c2.fallbackFrameSourceFactory = { _, _ in pollingMock }
        c2.showsCaptureUI = false
        c2.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { pollingMock.startCount == 1 })
        pollingMock.emit(initial)
        #expect(await waitForScrollCondition { c2.phase == .ready })
        #expect(failingMock.stopCount >= 1)
        c2.cancel()
    }

    @Test("systemStoppedStream interruption keeps canvas exportable and offers Continue without fallback")
    func systemStoppedStreamInterruptionKeepsExportAndContinue() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let mock = MockScrollFrameSource()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        var fallbackUsed = false
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        coordinator.fallbackFrameSourceFactory = { _, _ in
            fallbackUsed = true
            return MockScrollFrameSource()
        }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        mock.emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })

        mock.emitInterruption(.systemStoppedStream)
        #expect(await waitForScrollCondition { coordinator.phase == .interrupted(.systemStoppedStream) })
        #expect(!fallbackUsed)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
        #expect(coordinator.previewPanel?.isContinueVisible == true)
        #expect(coordinator.previewPanel?.statusText == L10n.tr("scroll.status.systemStopped"))

        coordinator.enterInterrupted(.displayChanged, statusText: L10n.tr("scroll.status.displayChanged"))
        #expect(coordinator.previewPanel?.isContinueVisible == false)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
    }

    @Test("Permission Recheck button checks current grant: guides when denied, resumes stream when re-granted")
    func permissionRecheckButtonChecksGrantAndResumes() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let mocks = SourceBox()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.primaryFrameSourceFactory = { _, _ in
            let mock = MockScrollFrameSource()
            mocks.items.append(mock)
            return mock
        }
        var granted = false
        var guideCount = 0
        var revokedNotifications = 0
        coordinator.isPermissionGrantedProvider = { granted }
        coordinator.onPermissionGuideRequested = { guideCount += 1 }
        coordinator.onPermissionRevoked = { revokedNotifications += 1 }
        defer { coordinator.cancel() }

        coordinator.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mocks.items.count == 1 && mocks.items[0].startCount == 1 })
        mocks.items[0].emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })

        mocks.items[0].emitInterruption(.permissionRevoked)
        #expect(await waitForScrollCondition { coordinator.phase == .interrupted(.permissionRevoked) })
        #expect(revokedNotifications == 1)
        #expect(coordinator.previewPanel?.isPermissionRecheckVisible == true)

        // Denied: Recheck requests manual guide once and never replays the revoked notification or restarts stream.
        coordinator.previewPanel?.onPermissionRecheck?()
        #expect(guideCount == 1)
        #expect(revokedNotifications == 1)
        #expect(mocks.items.count == 1)
        #expect(coordinator.phase == .interrupted(.permissionRevoked))

        // Re-granted: Recheck restarts the stream with rebase and restores ready state.
        granted = true
        coordinator.previewPanel?.onPermissionRecheck?()
        #expect(await waitForScrollCondition { mocks.items.count == 2 && coordinator.phase == .ready })
        #expect(guideCount == 1)
        #expect(revokedNotifications == 1)
        #expect(coordinator.previewPanel?.isPermissionRecheckVisible == false)
    }

    @Test("Starting export immediately after Done cancels stale Done completion and is not overwritten by it")
    func exportImmediatelyAfterDoneNotOverwritten() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let mocks = SourceBox()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.showsCaptureUI = true
        coordinator.primaryFrameSourceFactory = { _, _ in
            let mock = MockScrollFrameSource()
            mocks.items.append(mock)
            return mock
        }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mocks.items.count == 1 && mocks.items[0].startCount == 1 })
        mocks.items[0].emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })

        coordinator.doneCapture()
        coordinator.performExport(.copy)
        #expect(await waitForScrollCondition { !coordinator.isActive })
        #expect(coordinator.phase == .idle)
        #expect(!coordinator.isExporting)
    }
}
