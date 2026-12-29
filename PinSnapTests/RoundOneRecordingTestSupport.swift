import CoreMedia
import CoreVideo
import Foundation
@testable import PinSnap

final class R1RecBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    func get() -> Value { lock.withLock { stored } }

    func update<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&stored) } }
}

final class GatedFirstAppendBackend: VideoWriterBackend, @unchecked Sendable {
    private let lock = NSLock()
    private let appendStarted = DispatchSemaphore(value: 0)
    private let releaseAppend = DispatchSemaphore(value: 0)
    private var hasBlockedAppend = false
    private var cancelCountValue = 0
    private var appendedCountValue = 0

    var isReadyForMoreMediaData: Bool { true }
    var cancelCount: Int { lock.withLock { cancelCountValue } }
    var appendedCount: Int { lock.withLock { appendedCountValue } }

    func waitForBlockedAppend() -> Bool {
        appendStarted.wait(timeout: .now() + 5) == .success
    }

    func releaseBlockedAppend() { releaseAppend.signal() }

    func startWriting() -> Bool { true }
    func startSession(atSourceTime _: CMTime) {}
    func endSession(atSourceTime _: CMTime) {}

    func append(_: CMSampleBuffer) -> Bool {
        let shouldBlock = lock.withLock { () -> Bool in
            if hasBlockedAppend { return false }
            hasBlockedAppend = true
            return true
        }
        if shouldBlock {
            appendStarted.signal()
            _ = releaseAppend.wait(timeout: .now() + 5)
        }
        lock.withLock { appendedCountValue += 1 }
        return true
    }

    func finishWriting(completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        completion(.success(()))
    }

    func cancelWriting() {
        lock.withLock { cancelCountValue += 1 }
    }
}

final class FailingAppendBackend: VideoWriterBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var appendCallsValue = 0
    private var cancelCountValue = 0

    var isReadyForMoreMediaData: Bool { true }
    var appendCalls: Int { lock.withLock { appendCallsValue } }
    var cancelCount: Int { lock.withLock { cancelCountValue } }

    func startWriting() -> Bool { true }
    func startSession(atSourceTime _: CMTime) {}
    func endSession(atSourceTime _: CMTime) {}

    func append(_: CMSampleBuffer) -> Bool {
        lock.withLock { appendCallsValue += 1 }
        return false
    }

    func finishWriting(completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        completion(.success(()))
    }

    func cancelWriting() {
        lock.withLock { cancelCountValue += 1 }
    }
}

final class QueuedOnlyWriter: VideoWriting, @unchecked Sendable {
    private let lock = NSLock()
    private let callbacks: VideoWriterCallbacks
    private var queued = 0
    private var flushed = 0
    private var didFireFirst = false

    init(callbacks: VideoWriterCallbacks) { self.callbacks = callbacks }

    var appendedFrameCount: Int { lock.withLock { flushed } }

    func append(sampleBuffer _: CMSampleBuffer, status: RecordingFrameStatus) {
        guard status == .complete else { return }
        let fireFirst = lock.withLock { () -> Bool in
            queued += 1
            guard !didFireFirst else { return false }
            didFireFirst = true
            return true
        }
        if fireFirst { callbacks.onFirstFrameAppended() }
    }

    func finish(completion: @escaping @Sendable (Result<VideoWriterSummary, Error>) -> Void) {
        let count = lock.withLock { () -> Int in
            flushed = queued
            return flushed
        }
        completion(.success(VideoWriterSummary(
            appendedFrameCount: count, droppedFrameCount: 0, durationSeconds: Double(count) / 30
        )))
    }

    func cancel() {}
    func currentSummary() async -> VideoWriterSummary {
        lock.withLock {
            VideoWriterSummary(appendedFrameCount: flushed, droppedFrameCount: 0, durationSeconds: 0)
        }
    }
}
