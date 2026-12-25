import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

private actor RebaseSequenceCapture: ScreenCapturing {
    private let images: [Int: CGImage]
    private var failingCalls: Set<Int>
    private var callCount = 0

    init(images: [Int: CGImage], failingCalls: Set<Int>) {
        self.images = images
        self.failingCalls = failingCalls
    }

    func captureRegion(
        displayID _: CGDirectDisplayID,
        localSelectionRect _: CGRect,
        screenSize _: CGSize,
        screenPixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        callCount += 1
        if failingCalls.remove(callCount) != nil {
            throw NSError(domain: "ScrollBaselineRecoveryTests", code: 7)
        }
        guard let image = images[callCount] else {
            throw NSError(domain: "ScrollBaselineRecoveryTests", code: 8)
        }
        return image
    }

    func captureFullScreen(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage {
        try await captureRegion(
            displayID: displayID,
            localSelectionRect: .zero,
            screenSize: .zero,
            screenPixelSize: pixelSize,
            excludingWindowNumbers: excludingWindowNumbers
        )
    }
}

@MainActor
struct ScrollBaselineRecoveryTests {
    @Test(
        "After noOverlap, failed baseline recapture stays paused without false success and recovers on retry"
    )
    func baselineCaptureFailureKeepsPausedAndAllowsRetry() async throws {
        let width = 120
        let frameHeight = 160
        let initial = try makePatternedImage(width: width, height: frameHeight, startY: 0)
        let jumped = try makeNoiseImage(width: width, height: frameHeight)
        let baseline = try makePatternedImage(width: width, height: frameHeight, startY: 540)
        let next = try makePatternedImage(width: width, height: frameHeight, startY: 580)
        // Sample 1 returns jumped; sample 2 (rebase baseline) fails; sample 3 retries baseline; sample 4 stitches next.
        let service = RebaseSequenceCapture(
            images: [1: jumped, 3: baseline, 4: next],
            failingCalls: [2]
        )
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.Rebase.\(UUID().uuidString)"))
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: PinManager(),
            pollInterval: .milliseconds(10),
            maxConsecutiveNoOverlapFrames: 1
        )
        coordinator.showsCaptureUI = false
        var statuses: [String] = []
        coordinator.onStatusMessage = { statuses.append($0) }
        let frame = CGRect(x: 0, y: 0, width: width, height: frameHeight)
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            visibleFrame: frame,
            screenScale: 1,
            localSelectionRect: frame,
            globalSelectionRect: frame,
            initialCroppedImage: initial,
            exportStyle: .none
        )
        defer { coordinator.cancel() }

        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.needsBaselineReset })
        coordinator.resumeSampling()
        #expect(await waitUntil { coordinator.isPaused && coordinator.samplingTask == nil })
        #expect(coordinator.needsBaselineReset)
        #expect(!statuses.contains { $0.contains(L10n.tr("scroll.status.rebased")) })

        coordinator.resumeSampling()
        #expect(await waitUntil { coordinator.lastStitchedHeight == 200 })
        #expect(!coordinator.needsBaselineReset)
        #expect(statuses.filter { $0.contains(L10n.tr("scroll.status.rebased")) }.count == 1)
    }

    @Test("Brief 1-2 frames without overlap do not pause immediately; valid frames resume automatic stitching")
    func transientNoOverlapDoesNotPauseAndRecovers() async throws {
        let width = 120
        let frameHeight = 160
        let initial = try makePatternedImage(width: width, height: frameHeight, startY: 0)
        let jumped1 = try makeNoiseImage(width: width, height: frameHeight)
        let jumped2 = try makeNoiseImage(width: width, height: frameHeight)
        let validNext = try makePatternedImage(width: width, height: frameHeight, startY: 50)
        let service = RebaseSequenceCapture(
            images: [1: jumped1, 2: jumped2, 3: validNext],
            failingCalls: []
        )
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.Transient.\(UUID().uuidString)"))
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: PinManager(),
            pollInterval: .milliseconds(10),
            maxConsecutiveNoOverlapFrames: 3
        )
        coordinator.showsCaptureUI = false
        let frame = CGRect(x: 0, y: 0, width: width, height: frameHeight)
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            visibleFrame: frame,
            screenScale: 1,
            localSelectionRect: frame,
            globalSelectionRect: frame,
            initialCroppedImage: initial,
            exportStyle: .none
        )
        defer { coordinator.cancel() }

        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.lastStitchedHeight == 210 })
        #expect(!coordinator.isPaused)
        #expect(!coordinator.needsBaselineReset)
        #expect(coordinator.consecutiveNoOverlapCount == 0)
    }

    @Test(
        "Default threshold pauses after 3 consecutive non-overlapping frames; returning to unchanged clears warning"
    )
    func defaultThresholdPausesAndUnchangedClearsTransientWarning() async throws {
        let width = 120
        let frameHeight = 160
        let initial = try makePatternedImage(width: width, height: frameHeight, startY: 0)
        let jumped = try makeNoiseImage(width: width, height: frameHeight)
        let recoveryService = RebaseSequenceCapture(
            images: [1: jumped, 2: initial],
            failingCalls: []
        )
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.UnchangedClear.\(UUID().uuidString)"))
        let recoveryCoordinator = ScrollCaptureCoordinator(
            screenCaptureService: recoveryService,
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        recoveryCoordinator.showsCaptureUI = false
        let frame = CGRect(x: 0, y: 0, width: width, height: frameHeight)
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            visibleFrame: frame,
            screenScale: 1,
            localSelectionRect: frame,
            globalSelectionRect: frame,
            initialCroppedImage: initial,
            exportStyle: .none
        )
        defer { recoveryCoordinator.cancel() }

        recoveryCoordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { recoveryCoordinator.consecutiveUnchangedCount >= 1 })
        #expect(!recoveryCoordinator.isTransientNoOverlapWarning)
        #expect(recoveryCoordinator.consecutiveNoOverlapCount == 0)
        recoveryCoordinator.cancel()

        let pauseService = RebaseSequenceCapture(
            images: [1: jumped, 2: jumped, 3: jumped],
            failingCalls: []
        )
        let pauseCoordinator = ScrollCaptureCoordinator(
            screenCaptureService: pauseService,
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        pauseCoordinator.showsCaptureUI = false
        defer { pauseCoordinator.cancel() }
        pauseCoordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { pauseCoordinator.needsBaselineReset })
        #expect(pauseCoordinator.isPaused)
        #expect(!pauseCoordinator.isTransientNoOverlapWarning)
        #expect(pauseCoordinator.consecutiveNoOverlapCount == 3)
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

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }

    private func makePatternedImage(width: Int, height: Int, startY: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let docY = row + startY
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                let wave = ((col * 5 + docY * 17) ^ (docY * 31)) & 0xFF
                pixels[idx] = UInt8((wave + docY * 7) & 0xFF)
                pixels[idx + 1] = UInt8((wave + docY * 13 + col) & 0xFF)
                pixels[idx + 2] = UInt8((wave + col * 11) & 0xFF)
            }
        }
        return try makeImage(pixels: &pixels, width: width, height: height)
    }

    private func makeNoiseImage(width: Int, height: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in stride(from: 0, to: pixels.count, by: 4) {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let byte = UInt8(truncatingIfNeeded: state >> 32)
            pixels[index] = byte
            pixels[index + 1] = byte ^ 0xFF
            pixels[index + 2] = UInt8(truncatingIfNeeded: state >> 48)
            pixels[index + 3] = 255
        }
        return try makeImage(pixels: &pixels, width: width, height: height)
    }

    private func makeImage(
        pixels: inout [UInt8],
        width: Int,
        height: Int
    ) throws -> CGImage {
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }
}
