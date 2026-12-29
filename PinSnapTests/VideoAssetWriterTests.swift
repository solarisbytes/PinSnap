import AVFoundation
import CoreMedia
import Foundation
@testable import PinSnap
import Testing

private final class FakeWriterBackend: VideoWriterBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var readyValue = true
    private var startWritingCountValue = 0
    private var startSessionTimesValue: [CMTime] = []
    private var endSessionTimesValue: [CMTime] = []
    private var appendedPTSValue: [CMTime] = []
    private var cancelCountValue = 0
    private var finishCountValue = 0
    private var storedFinish: (@Sendable (Result<Void, Error>) -> Void)?

    var manualFinish = false

    var ready: Bool {
        get { lock.withLock { readyValue } }
        set { lock.withLock { readyValue = newValue } }
    }

    var startWritingCount: Int { lock.withLock { startWritingCountValue } }
    var startSessionTimes: [CMTime] { lock.withLock { startSessionTimesValue } }
    var endSessionTimes: [CMTime] { lock.withLock { endSessionTimesValue } }
    var appendedPTS: [CMTime] { lock.withLock { appendedPTSValue } }
    var cancelCount: Int { lock.withLock { cancelCountValue } }
    var finishCount: Int { lock.withLock { finishCountValue } }

    var isReadyForMoreMediaData: Bool { ready }

    func startWriting() -> Bool {
        lock.withLock { startWritingCountValue += 1 }
        return true
    }

    func startSession(atSourceTime: CMTime) {
        lock.withLock { startSessionTimesValue.append(atSourceTime) }
    }

    func endSession(atSourceTime: CMTime) {
        lock.withLock { endSessionTimesValue.append(atSourceTime) }
    }

    func append(_ sampleBuffer: CMSampleBuffer) -> Bool {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        lock.withLock { appendedPTSValue.append(pts) }
        return true
    }

    func finishWriting(completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        let finishNow: Bool = lock.withLock {
            finishCountValue += 1
            if manualFinish {
                storedFinish = completion
                return false
            }
            return true
        }
        if finishNow { completion(.success(())) }
    }

    func completeManualFinish() {
        let completion: (@Sendable (Result<Void, Error>) -> Void)? = lock.withLock {
            let value = storedFinish
            storedFinish = nil
            return value
        }
        completion?(.success(()))
    }

    func cancelWriting() {
        lock.withLock { cancelCountValue += 1 }
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

struct VideoAssetWriterTests {
    private func makeCallbacks(
        firstFrameCount: LockedBox<Int> = LockedBox(0),
        warnings: LockedBox<[Int]> = LockedBox([])
    ) -> VideoWriterCallbacks {
        VideoWriterCallbacks(
            onFirstFrameAppended: { firstFrameCount.value += 1 },
            onDropWarning: { count in warnings.value += [count] },
            onFailure: { _ in }
        )
    }

    private func finishResult(
        of writer: VideoAssetWriter
    ) async -> Result<VideoWriterSummary, Error> {
        await withCheckedContinuation { continuation in
            writer.finish { result in continuation.resume(returning: result) }
        }
    }

    @Test(
        "Backpressure drops without blocking or starting session; lazy start, monotonic PTS, and idle tail endSession"
    )
    func backpressureLazyStartAndTail() async throws {
        let backend = FakeWriterBackend()
        backend.ready = false
        let firstFrames = LockedBox(0)
        let writer = VideoAssetWriter(
            testingBackend: backend,
            callbacks: makeCallbacks(firstFrameCount: firstFrames)
        )
        for index in 0 ..< 3 {
            try writer.append(
                sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(
                    seconds: Double(index),
                    preferredTimescale: 600
                )),
                status: .complete
            )
        }
        let beforeReady = await writer.currentSummary()
        #expect(beforeReady.appendedFrameCount == 0)
        #expect(beforeReady.droppedFrameCount == 3)
        #expect(backend.startWritingCount == 0)
        #expect(backend.startSessionTimes.isEmpty)

        backend.ready = true
        let base = CMTime(value: 2, timescale: 1)
        try writer.append(sampleBuffer: TestSampleBufferFactory.make(pts: base), status: .complete)
        try writer.append(sampleBuffer: TestSampleBufferFactory.make(pts: base), status: .complete)
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 3, timescale: 2)),
            status: .complete
        )
        // Non-content statuses never append content but idle advances tail.
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 5, timescale: 1)),
            status: .idle
        )
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 6, timescale: 1)),
            status: .started
        )
        let summary = await writer.currentSummary()
        #expect(summary.appendedFrameCount == 1)
        #expect(backend.startWritingCount == 1)
        #expect(backend.startSessionTimes == [base])
        #expect(backend.appendedPTS == [base])
        #expect(firstFrames.value == 1)

        let result = try await finishResult(of: writer).get()
        #expect(result.appendedFrameCount == 1)
        #expect(backend.endSessionTimes.count == 1)
        #expect(abs((backend.endSessionTimes.last?.seconds ?? 0) - 5.0) < 0.0001)
        #expect(abs(result.durationSeconds - 3.0) < 0.0001)
    }

    @Test("More than 30 backpressure drops in 10s sliding window warns once using synthetic PTS timestamps")
    func slidingWindowDropWarning() async throws {
        let warnings = LockedBox<[Int]>([])
        let backend = FakeWriterBackend()
        backend.ready = false
        let writer = VideoAssetWriter(testingBackend: backend, callbacks: makeCallbacks(warnings: warnings))

        for index in 0 ..< 30 {
            let pts = CMTime(seconds: 100 + Double(index) * 0.1, preferredTimescale: 600)
            try writer.append(sampleBuffer: TestSampleBufferFactory.make(pts: pts), status: .complete)
        }
        _ = await writer.currentSummary()
        #expect(warnings.value.isEmpty)

        for index in 30 ..< 40 {
            let pts = CMTime(seconds: 100 + Double(index) * 0.1, preferredTimescale: 600)
            try writer.append(sampleBuffer: TestSampleBufferFactory.make(pts: pts), status: .complete)
        }
        _ = await writer.currentSummary()
        #expect(warnings.value.count == 1)
        #expect(warnings.value.first == 31)

        // Fresh writer: old drops outside the 10s window do not count toward the threshold.
        let secondWarnings = LockedBox<[Int]>([])
        let backend2 = FakeWriterBackend()
        backend2.ready = false
        let writer2 = VideoAssetWriter(testingBackend: backend2, callbacks: makeCallbacks(warnings: secondWarnings))
        for index in 0 ..< 30 {
            let pts = CMTime(seconds: Double(index) * 0.1, preferredTimescale: 600)
            try writer2.append(sampleBuffer: TestSampleBufferFactory.make(pts: pts), status: .complete)
        }
        for index in 0 ..< 5 {
            let pts = CMTime(seconds: 50 + Double(index) * 0.05, preferredTimescale: 600)
            try writer2.append(sampleBuffer: TestSampleBufferFactory.make(pts: pts), status: .complete)
        }
        _ = await writer2.currentSummary()
        #expect(secondWarnings.value.isEmpty)
        writer2.cancel()
        writer.cancel()
    }

    @Test("Cancel prevents appends and finish timeout guard cancels backend via injected scheduler without sleeps")
    func cancelAndFinishTimeout() async throws {
        let backend = FakeWriterBackend()
        let writer = VideoAssetWriter(testingBackend: backend, callbacks: makeCallbacks())
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 0, timescale: 1)),
            status: .complete
        )
        _ = await writer.currentSummary()
        writer.cancel()
        _ = await writer.currentSummary()
        #expect(backend.cancelCount == 1)
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 1, timescale: 1)),
            status: .complete
        )
        let afterCancel = await writer.currentSummary()
        #expect(afterCancel.appendedFrameCount == 1)
        let cancelledFinish = await finishResult(of: writer)
        if case let .failure(error) = cancelledFinish {
            #expect(error as? VideoAssetWriterError == .cancelled)
        } else {
            Issue.record("Expected cancelled writer finish to fail")
        }

        // Timeout path driven purely by captured scheduler closure.
        let timeoutBox = LockedBox<(@Sendable () -> Void)?>(nil)
        let timeoutBackend = FakeWriterBackend()
        timeoutBackend.manualFinish = true
        let timeoutWriter = VideoAssetWriter(
            testingBackend: timeoutBackend,
            callbacks: makeCallbacks(),
            timeoutScheduler: { _, work in timeoutBox.value = work }
        )
        try timeoutWriter.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 0, timescale: 1)),
            status: .complete
        )
        _ = await timeoutWriter.currentSummary()
        let finishOutcome = LockedBox<Result<VideoWriterSummary, Error>?>(nil)
        timeoutWriter.finish { result in finishOutcome.value = result }
        _ = await timeoutWriter.currentSummary()
        #expect(timeoutBackend.finishCount == 1)
        #expect(timeoutBox.value != nil)
        timeoutBox.value?()
        _ = await timeoutWriter.currentSummary()
        if case let .failure(error)? = finishOutcome.value {
            #expect(error as? VideoAssetWriterError == .finishTimedOut)
        } else {
            Issue.record("Expected timeout finish failure")
        }
        #expect(timeoutBackend.cancelCount >= 1)
    }

    @Test("Video settings use H.264 MP4 codec, exact even dimensions, expected fps, and text-legible bitrate")
    func videoSettingsContract() throws {
        let settings = VideoAssetWriter.videoSettings(width: 2560, height: 1440, fps: 60)
        #expect(settings[AVVideoCodecKey] as? AVVideoCodecType == .h264)
        #expect(settings[AVVideoWidthKey] as? Int == 2560)
        #expect(settings[AVVideoHeightKey] as? Int == 1440)
        let compression = try #require(settings[AVVideoCompressionPropertiesKey] as? [String: Any])
        #expect(compression[AVVideoExpectedSourceFrameRateKey] as? Int == 60)
        #expect(compression[AVVideoMaxKeyFrameIntervalKey] as? Int == 120)
        #expect(settings[AVVideoExpectedSourceFrameRateKey] == nil)
        #expect(settings[AVVideoMaxKeyFrameIntervalKey] == nil)
        let bitrate = try #require(compression[AVVideoAverageBitRateKey] as? Int)
        #expect(bitrate >= 6_000_000 && bitrate <= 80_000_000)
        #expect(compression[AVVideoProfileLevelKey] as? String == AVVideoProfileLevelH264HighAutoLevel)
    }
}
