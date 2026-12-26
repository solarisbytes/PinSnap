import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct ScrollBaselineRecoveryTests {
    @Test("Source backpressure gap raises persistent warning and later matching frames still commit")
    @MainActor
    func sourceBackpressureGapRaisesPersistentWarning() async throws {
        let width = 120
        let height = 160
        let doc = makeScrollDocumentPixels(width: width, height: 500)
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: height
        ))
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 40,
            frameHeight: height
        ))

        let mock = MockScrollFrameSource()
        let pb = makeIsolatedScrollPasteboard()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: AuditLikeScrollCapture(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.showsCaptureUI = true
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: f0), copyAsFileEnabled: false)
        #expect(await waitForScrollCondition { mock.startCount == 1 })

        mock.emit(f0)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        mock.emitGap()
        #expect(await waitForScrollCondition { coordinator.hasGapWarning })
        #expect(coordinator.previewPanel?.statusText == L10n.tr("scroll.status.gapWarning"))
        #expect(!coordinator.isPaused)

        mock.emit(f1)
        #expect(await waitForScrollCondition { coordinator.lastStitchedHeight == height + 40 })
        #expect(coordinator.hasGapWarning)
        #expect(coordinator.phase == .capturing)
    }

    @Test("Confirmed post-gap 2-frame downward scroll appends post-gap rows and advances reference")
    func confirmedTwoTransitionGapRebasesAndAppendsPostGapRows() throws {
        let width = 120
        let height = 160
        let doc = makeScrollDocumentPixels(width: width, height: 1200)
        let postGapDoc = makeScrollDocumentPixels(width: width, height: 1200, seedOffset: 5000)
        var harness = ScrollPipelineHarness(maxConsecutiveNoOverlapFrames: 3)
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: height
        ))
        #expect(harness.append(f0) == .initialized(height: height))

        // Jump to unrelated content (no overlap), then scroll consistently: 500 -> 540 -> 580.
        let j0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: postGapDoc,
            docWidth: width,
            startY: 500,
            frameHeight: height
        ))
        let j1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: postGapDoc,
            docWidth: width,
            startY: 540,
            frameHeight: height
        ))
        let j2 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: postGapDoc,
            docWidth: width,
            startY: 580,
            frameHeight: height
        ))
        #expect(harness.append(j0) == .noOverlap)
        #expect(harness.append(j1) == .noOverlap)
        let rebased = harness.append(j2)
        #expect(rebased == .appended(deltaHeight: 40, totalHeight: height + 40))
        #expect(harness.pipeline.hasGapWarning)
        #expect(!harness.pipeline.isInGapRecovery)

        // Reference must have advanced to J2: a further normal +30 scroll continues cleanly from 580.
        let next = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: postGapDoc,
            docWidth: width,
            startY: 610,
            frameHeight: height
        ))
        #expect(harness.append(next) == .appended(deltaHeight: 30, totalHeight: height + 70))
        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.height == height + 70)
    }

    @Test("Foreign static or non-scrolling popup for >N frames never triggers auto-rebase onto it")
    func popupOcclusionNeverAutoRebases() throws {
        let width = 120
        let height = 160
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        var harness = ScrollPipelineHarness(maxConsecutiveNoOverlapFrames: 3)
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: height
        ))
        #expect(harness.append(f0) == .initialized(height: height))

        // Static Spotlight-like window repeated many times.
        let popup = try unwrapScrollRequired(makeNoiseScrollImage(width: width, height: height))
        for _ in 0 ..< 6 {
            _ = harness.append(popup)
        }
        // Animated foreign window whose consecutive frames do not agree on downward motion.
        for seed in 1 ... 4 {
            let frame = try unwrapScrollRequired(makeNoiseScrollImage(
                width: width,
                height: height,
                seed: UInt64(seed * 99991)
            ))
            _ = harness.append(frame)
        }
        #expect(harness.height == height)
        #expect(!harness.pipeline.hasGapWarning)

        // Returning to the original document still matches the original committed reference seamlessly.
        let back = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 45,
            frameHeight: height
        ))
        #expect(harness.append(back) == .appended(deltaHeight: 45, totalHeight: height + 45))
        #expect(!harness.pipeline.hasGapWarning)
    }

    @Test("Transient 1-2 no-overlap frames keep capturing and recover without manual resume")
    func transientNoOverlapDoesNotPauseAndRecovers() throws {
        let width = 120
        let height = 160
        let doc = makeScrollDocumentPixels(width: width, height: 400)
        var harness = ScrollPipelineHarness()
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: height
        ))
        let noise1 = try unwrapScrollRequired(makeNoiseScrollImage(width: width, height: height, seed: 11))
        let noise2 = try unwrapScrollRequired(makeNoiseScrollImage(width: width, height: height, seed: 22))
        let valid = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 50,
            frameHeight: height
        ))

        #expect(harness.append(f0) == .initialized(height: height))
        #expect(harness.append(noise1) == .noOverlap)
        #expect(harness.append(noise2) == .noOverlap)
        #expect(harness.append(valid) == .appended(deltaHeight: 50, totalHeight: height + 50))
        #expect(!harness.pipeline.hasGapWarning)
        #expect(harness.pipeline.consecutiveNoOverlapCount == 0)
    }

    @Test("ScreenCaptureService does not trigger cache-invalidation retries on cancellation or CancellationError")
    func filterCacheDoesNotRetryOnCancellation() async {
        #expect(!ScreenCaptureService.shouldRetryAfterCachedCaptureError(CancellationError()))
        #expect(ScreenCaptureService.shouldRetryAfterCachedCaptureError(NSError(domain: "Test", code: 1)))

        let cancelledResult = await Task {
            withUnsafeCurrentTask { task in task?.cancel() }
            return ScreenCaptureService.shouldRetryAfterCachedCaptureError(NSError(domain: "Test", code: 2))
        }.value
        #expect(!cancelledResult)
    }
}

private actor AuditLikeScrollCapture: ScreenCapturing {
    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        throw NSError(domain: "AuditLikeScrollCapture", code: 1)
    }
}
