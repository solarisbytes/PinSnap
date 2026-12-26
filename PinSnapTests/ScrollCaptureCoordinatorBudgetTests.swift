import AppKit
@testable import PinSnap
import Testing

@MainActor
extension ScrollCaptureCoordinatorTests {
    @Test("Initial frame at budget transitions directly to deterministic finished with exportable canvas")
    func initialFrameAtLimitEntersFinished() async throws {
        let image = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 100, height: 120))
        let mock = MockScrollFrameSource()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let tightLimits = ScrollStitchLimits(
            maxHeightPixels: 100,
            maxTotalPixels: 1_000_000,
            minShiftPixels: 4,
            minOverlapFraction: 0.12,
            maxOverlapSearchPixels: 160
        )
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager(),
            limits: tightLimits
        )
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: image), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        mock.emit(image)
        #expect(await waitForScrollCondition { coordinator.phase == .finished && coordinator.isLimitReached })
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
        #expect(coordinator.previewPanel?.isContinueVisible == false)
        #expect(coordinator.activeSource == nil)
        coordinator.continueCapture()
        #expect(coordinator.phase == .finished)
    }

    @Test("80% budget warning appears before hard stop; reaching budget stops deterministically in finished")
    func budgetWarningAndDeterministicStop() async throws {
        let width = 120
        let frameHeight = 100
        let doc = makeScrollDocumentPixels(width: width, height: 2000)
        let limits = ScrollStitchLimits(
            maxHeightPixels: 480,
            maxTotalPixels: 10_000_000,
            minShiftPixels: 4,
            minOverlapFraction: 0.12,
            maxOverlapSearchPixels: 160
        )
        let mock = MockScrollFrameSource()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager(),
            limits: limits
        )
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        defer { coordinator.cancel() }
        let initialFrame = try makeBudgetFrame(doc: doc, width: width, start: 0, height: frameHeight)
        coordinator.start(request: makeScrollRequest(image: initialFrame), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        mock.emit(initialFrame)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })

        for start in [60, 120, 180, 240, 300] {
            try mock.emit(makeBudgetFrame(doc: doc, width: width, start: start, height: frameHeight))
        }
        // Cumulative height 400 >= 80% of 480 (384), still below hard stop 480.
        #expect(await waitForScrollCondition { coordinator.lastStitchedHeight == 400 })
        #expect(coordinator.hasBudgetWarning)
        #expect(coordinator.phase == .capturing)
        #expect(coordinator.previewPanel?.statusText == L10n.format("scroll.status.budgetWarning", 80))

        // Next overlapping steps clamp to 480 and stop deterministically in finished.
        let fNext = try makeBudgetFrame(doc: doc, width: width, start: 370, height: frameHeight)
        mock.emit(fNext)
        #expect(await waitForScrollCondition { coordinator.lastStitchedHeight == 470 })
        let fOver = try makeBudgetFrame(doc: doc, width: width, start: 430, height: frameHeight)
        mock.emit(fOver)
        #expect(await waitForScrollCondition { coordinator.phase == .finished && coordinator.isLimitReached })
        #expect(coordinator.lastStitchedHeight == 480)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
    }

    @Test("Color space change mid-stream is an explicit interruption, not a silent invalidFrame loop")
    func colorSpaceMismatchExplicitInterruption() async throws {
        let doc = makeScrollDocumentPixels(width: 120, height: 400)
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: 120,
            startY: 0,
            frameHeight: 160
        ))
        let p3 = try unwrapScrollRequired(CGColorSpace(name: CGColorSpace.displayP3))
        let fP3 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: 120, startY: 30, frameHeight: 160, colorSpace: p3
        ))
        let mock = MockScrollFrameSource()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: f0), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        mock.emit(f0)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        mock.emit(fP3)
        #expect(await waitForScrollCondition { coordinator.phase.isInterruptedValue })
        #expect(coordinator.previewPanel?.statusText == L10n.tr("scroll.status.formatMismatch"))
        #expect(coordinator.activeSource == nil)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
    }

    @Test("Allocation failure update interrupts explicitly and keeps committed canvas exportable")
    func allocationFailureInterruptsExplicitly() async throws {
        let image = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let mock = MockScrollFrameSource()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: image), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        let token = try #require(coordinator.activeSourceToken)
        mock.emit(image)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        coordinator.handlePipelineUpdate(
            ScrollSessionUpdate(
                status: .allocationFailed,
                width: 120,
                height: 160,
                frameCount: 1,
                isLimitReached: false,
                hasGapWarning: false,
                isInGapRecovery: false,
                consecutiveNoOverlapCount: 0,
                effectiveMaxHeight: 1000,
                didCommitContent: false,
                thumbnail: nil
            ),
            token: token
        )
        #expect(coordinator.phase.isInterruptedValue)
        #expect(coordinator.previewPanel?.statusText == L10n.tr("scroll.status.allocationFailed"))
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
        #expect(coordinator.activeSource == nil)
    }

    @Test("Export copy (including file mode) and styled pin scaling share unified pipeline")
    func exportCopyFileAndStyledPin() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 240))
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let isolated = try makeIsolatedImageSaveService()
        defer { isolated.cleanup() }

        let mock1 = MockScrollFrameSource()
        let pinManager = PinManager()
        let c1 = makeCoordinator(service: pb.service, pinManager: pinManager, imageSave: isolated.service)
        c1.primaryFrameSourceFactory = { _, _ in mock1 }
        c1.showsCaptureUI = false
        var statuses: [String] = []
        c1.onStatusMessage = { statuses.append($0) }
        c1.start(request: makeScrollRequest(image: initial, screenScale: 2), copyAsFileEnabled: true)
        #expect(await waitForScrollCondition { mock1.startCount == 1 })
        mock1.emit(initial)
        #expect(await waitForScrollCondition { c1.phase == .ready })
        c1.performExport(.copy)
        #expect(await waitForScrollCondition { !c1.isActive })
        #expect(statuses.contains(L10n.tr("scroll.copy.file")))
        let copiedURLs = pb.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(copiedURLs?.isEmpty == false)

        let mock2 = MockScrollFrameSource()
        let c2 = makeCoordinator(service: pb.service, pinManager: pinManager, imageSave: isolated.service)
        c2.primaryFrameSourceFactory = { _, _ in mock2 }
        c2.showsCaptureUI = false
        c2.start(
            request: makeScrollRequest(image: initial, screenScale: 2, exportStyle: .cardPreset),
            copyAsFileEnabled: false
        )
        #expect(await waitForScrollCondition { mock2.startCount == 1 })
        mock2.emit(initial)
        #expect(await waitForScrollCondition { c2.phase == .ready })
        c2.performExport(.pin)
        #expect(await waitForScrollCondition { !c2.isActive })
        let styledPin = try unwrapScrollRequired(pinManager.items.first)
        if case let .image(styledImg) = styledPin.content {
            #expect(styledImg.width > initial.width)
            #expect(styledImg.height > initial.height)
        } else {
            Issue.record("Expected an image pin to be created")
        }
        #expect(!styledPin.window.hasShadow)
        pinManager.closeAll()
    }

    private func makeBudgetFrame(doc: [UInt8], width: Int, start: Int, height: Int) throws -> CGImage {
        try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: start,
            frameHeight: height
        ))
    }

    private func makeCoordinator(
        service: PasteboardService,
        pinManager: PinManager,
        imageSave: ImageSaveService
    ) -> ScrollCaptureCoordinator {
        ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: service,
            pinManager: pinManager,
            imageSaveService: imageSave
        )
    }
}
