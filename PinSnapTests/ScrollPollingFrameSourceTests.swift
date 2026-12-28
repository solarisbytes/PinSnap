import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

/// Counterexample tests for `PollingScrollFrameSource` restart semantics: a second `start()` on the same instance
/// must cancel and replace the previous polling loop instead of leaking a detached poller.
struct ScrollPollingFrameSourceTests {
    /// `ScreenCapturing` double whose `captureRegion` parks every call on a test-controlled continuation. Cancelling
    /// the polling task resumes its parked call synchronously with `CancellationError`, so loop replacement is
    /// observable deterministically without timed waits.
    private final class GatedRegionCaptureService: ScreenCapturing, @unchecked Sendable {
        private let lock = NSLock()
        private let image: CGImage
        private var parked: [CheckedContinuation<CGImage, Error>] = []
        private var parkedObservers: [CheckedContinuation<Void, Never>] = []
        private var captureCallCount = 0
        private var cancellationResumeCount = 0

        init(image: CGImage) {
            self.image = image
        }

        var parkedCount: Int { lock.withLock { parked.count } }
        var captureCalls: Int { lock.withLock { captureCallCount } }
        var cancellationResumes: Int { lock.withLock { cancellationResumeCount } }

        func captureFullScreen(
            displayID _: CGDirectDisplayID,
            pixelSize _: CGSize,
            excludingWindowNumbers _: [Int]
        ) async throws -> CGImage {
            throw NSError(domain: "GatedRegionCaptureService", code: 1)
        }

        func captureRegion(
            displayID _: CGDirectDisplayID,
            localSelectionRect _: CGRect,
            screenSize _: CGSize,
            screenPixelSize _: CGSize,
            excludingWindowNumbers _: [Int]
        ) async throws -> CGImage {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    registerParked(continuation)
                }
            } onCancel: { [self] in
                resumeOneParked(with: CancellationError())
            }
        }

        /// Suspends until at least `count` calls are parked; guaranteed to complete while a polling loop is live.
        func waitUntilParked(count: Int) async {
            if lock.withLock({ parked.count >= count }) { return }
            await withCheckedContinuation { continuation in
                let satisfied = lock.withLock {
                    if parked.count >= count { return true }
                    parkedObservers.append(continuation)
                    return false
                }
                if satisfied { continuation.resume() }
            }
        }

        func resumeAllParked() {
            let toResume = lock.withLock {
                let current = parked
                parked = []
                return current
            }
            for continuation in toResume {
                continuation.resume(returning: image)
            }
        }

        private func registerParked(_ continuation: CheckedContinuation<CGImage, Error>) {
            let observers: [CheckedContinuation<Void, Never>] = lock.withLock {
                captureCallCount += 1
                parked.append(continuation)
                let current = parkedObservers
                parkedObservers = []
                return current
            }
            for observer in observers { observer.resume() }
        }

        private func resumeOneParked(with error: Error) {
            let resumed: CheckedContinuation<CGImage, Error>? = lock.withLock {
                guard !parked.isEmpty else { return nil }
                cancellationResumeCount += 1
                return parked.removeFirst()
            }
            resumed?.resume(throwing: error)
        }
    }

    /// Lock-confined handler-delivery counter with wait-until support; the surviving loop's delivery is guaranteed,
    /// so no timed waits are needed.
    private final class DeliveryCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var observers: [CheckedContinuation<Void, Never>] = []

        var currentCount: Int { lock.withLock { count } }

        func increment() {
            let toResume: [CheckedContinuation<Void, Never>] = lock.withLock {
                count += 1
                let current = observers
                observers = []
                return current
            }
            for observer in toResume { observer.resume() }
        }

        func waitUntil(atLeast target: Int) async {
            if lock.withLock({ count >= target }) { return }
            await withCheckedContinuation { continuation in
                let satisfied = lock.withLock {
                    if count >= target { return true }
                    observers.append(continuation)
                    return false
                }
                if satisfied { continuation.resume() }
            }
        }
    }

    @Test("Second start() on PollingScrollFrameSource cancels and replaces the previous polling loop")
    func restartCancelsPreviousPollingLoop() async throws {
        let width = 16
        let height = 16
        let image = try unwrapScrollRequired(makeScrollImage(
            from: [UInt8](repeating: 255, count: width * height * 4),
            width: width,
            height: height
        ))
        let service = GatedRegionCaptureService(image: image)
        let source = PollingScrollFrameSource(
            spec: ScrollStreamSpec(
                displayID: 1,
                sourceRect: CGRect(x: 0, y: 0, width: 16, height: 16),
                width: width,
                height: height
            ),
            localSelectionRect: CGRect(x: 0, y: 0, width: 16, height: 16),
            screenSize: CGSize(width: 16, height: 16),
            screenPixelSize: CGSize(width: 16, height: 16),
            screenCaptureService: service,
            pollInterval: .seconds(60),
            excludedWindowNumbers: []
        )
        let deliveries = DeliveryCounter()
        let handler: @Sendable (PixelFrameView) -> Void = { _ in deliveries.increment() }

        // Loop 1 parks inside its first gated capture.
        try await source.start(handler: handler, onEvent: { _ in })
        await service.waitUntilParked(count: 1)
        #expect(service.captureCalls == 1)

        // A second start() must synchronously cancel the parked loop 1 (observed as a cancellation resume).
        try await source.start(handler: handler, onEvent: { _ in })
        #expect(service.cancellationResumes == 1)

        // The replacement loop parks its own capture and delivers exactly one frame when released.
        await service.waitUntilParked(count: 1)
        #expect(service.captureCalls == 2)
        service.resumeAllParked()
        await deliveries.waitUntil(atLeast: 1)
        #expect(deliveries.currentCount == 1)

        // stop() tears down the surviving loop; no parked captures or leaked pollers remain.
        source.stop()
        #expect(service.parkedCount == 0)
        #expect(service.captureCalls == 2)
    }
}
