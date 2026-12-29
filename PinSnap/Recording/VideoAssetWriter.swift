import AVFoundation
import CoreMedia
import Foundation

/// CMSampleBuffer is marked non-Sendable by the SDK even though CoreMedia sample buffers are immutable,
/// reference-counted CF objects. Ownership is retained by the wrapper for the lifetime of a single block on the
/// serial writer queue; no mutable shared state is touched through this box.
struct SendableSampleBuffer: @unchecked Sendable {
    let sampleBuffer: CMSampleBuffer
}

struct VideoWriterSummary: Equatable, Sendable {
    var appendedFrameCount: Int
    var droppedFrameCount: Int
    var durationSeconds: TimeInterval
}

struct VideoWriterCallbacks: Sendable {
    var onFirstFrameAppended: @Sendable () -> Void
    var onDropWarning: @Sendable (Int) -> Void
    var onFailure: @Sendable (Error) -> Void
}

protocol VideoWriting: Sendable {
    var appendedFrameCount: Int { get }
    func append(sampleBuffer: CMSampleBuffer, status: RecordingFrameStatus)
    func finish(completion: @escaping @Sendable (Result<VideoWriterSummary, Error>) -> Void)
    func cancel()
    func currentSummary() async -> VideoWriterSummary
}

enum VideoAssetWriterError: Error, Equatable {
    case cannotCreateWriter
    case cannotAddInput
    case startWritingFailed
    case appendFailed
    case finishFailed
    case finishTimedOut
    case cancelled
}

protocol VideoWriterBackend: Sendable {
    var isReadyForMoreMediaData: Bool { get }
    func startWriting() -> Bool
    func startSession(atSourceTime: CMTime)
    func endSession(atSourceTime: CMTime)
    func append(_ sampleBuffer: CMSampleBuffer) -> Bool
    func finishWriting(completion: @escaping @Sendable (Result<Void, Error>) -> Void)
    func cancelWriting()
}

/// Serial-queue-confined AVAssetWriter adapter. Thread safety is guaranteed by VideoAssetWriter's serial queue.
final class AVAssetWriterBackend: VideoWriterBackend, @unchecked Sendable {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput

    init(outputURL: URL, width: Int, height: Int, fps: Int) throws {
        guard !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw VideoAssetWriterError.cannotCreateWriter
        }
        writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: VideoAssetWriter.videoSettings(width: width, height: height, fps: fps)
        )
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw VideoAssetWriterError.cannotAddInput }
        writer.add(input)
    }

    /// AVAssetWriterInput reports not-ready before startWriting; session start itself must not be backpressure-dropped.
    var isReadyForMoreMediaData: Bool { writer.status != .writing || input.isReadyForMoreMediaData }

    func startWriting() -> Bool { writer.startWriting() }
    func startSession(atSourceTime: CMTime) { writer.startSession(atSourceTime: atSourceTime) }
    func endSession(atSourceTime: CMTime) { writer.endSession(atSourceTime: atSourceTime) }
    func append(_ sampleBuffer: CMSampleBuffer) -> Bool { input.append(sampleBuffer) }

    func finishWriting(completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        guard writer.status == .writing else {
            completion(.failure(VideoAssetWriterError.finishFailed))
            return
        }
        writer.finishWriting { [self] in
            if writer.status == .completed {
                completion(.success(()))
            } else {
                completion(.failure(writer.error ?? VideoAssetWriterError.finishFailed))
            }
        }
    }

    func cancelWriting() {
        writer.cancelWriting()
    }
}

/// Dedicated serial-queue H.264 video writer with lazy session start, non-blocking backpressure drops, sliding-window
/// overload warnings, monotonic PTS tracking, tail endSession correction, and bounded finish timeout.
typealias VideoWriterTimeoutScheduler = @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

final class VideoAssetWriter: VideoWriting, @unchecked Sendable {
    static let dropWarningThreshold = 30
    static let dropWindowSeconds: TimeInterval = 10
    static let defaultMaxPendingAdmissions = 12

    private let queue: DispatchQueue
    private let backend: any VideoWriterBackend
    private let callbacks: VideoWriterCallbacks
    private let finishTimeout: TimeInterval
    private let timeoutScheduler: VideoWriterTimeoutScheduler
    private let maxPendingAdmissions: Int
    private let admissionLock = NSLock()
    private var pendingAdmissionCount = 0

    private var timeline: RecordingTimeline
    private var sessionStarted = false
    private var isFinishing = false
    private var isCancelled = false
    private var didNotifyFailure = false
    private var finishCompleted = false
    private var finishResult: Result<VideoWriterSummary, Error>?
    private var finishCompletions: [@Sendable (Result<VideoWriterSummary, Error>) -> Void] = []
    private var backpressureDropTimestamps: [TimeInterval] = []
    private var didEmitDropWarning = false

    private let snapshotLock = NSLock()
    private var snapshot = VideoWriterSummary(appendedFrameCount: 0, droppedFrameCount: 0, durationSeconds: 0)

    var appendedFrameCount: Int { snapshotLock.withLock { snapshot.appendedFrameCount } }

    init(
        outputURL: URL,
        geometry: RecordingGeometry,
        configuration: RecordingConfiguration,
        callbacks: VideoWriterCallbacks,
        finishTimeout: TimeInterval = 15,
        queueLabel: String = "io.github.solarisbytes.PinSnap.videoWriter",
        timeoutScheduler: VideoWriterTimeoutScheduler? = nil,
        maxPendingAdmissions: Int = VideoAssetWriter.defaultMaxPendingAdmissions
    ) throws {
        backend = try AVAssetWriterBackend(
            outputURL: outputURL,
            width: geometry.width,
            height: geometry.height,
            fps: configuration.fps
        )
        timeline = RecordingTimeline(fps: configuration.fps)
        self.callbacks = callbacks
        self.finishTimeout = finishTimeout
        self.maxPendingAdmissions = max(1, maxPendingAdmissions)
        queue = DispatchQueue(label: queueLabel)
        self.timeoutScheduler = timeoutScheduler ?? { delay, work in
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    init(
        testingBackend backend: any VideoWriterBackend,
        callbacks: VideoWriterCallbacks,
        finishTimeout: TimeInterval = 15,
        queueLabel: String = "io.github.solarisbytes.PinSnap.videoWriterTests",
        timeoutScheduler: VideoWriterTimeoutScheduler? = nil,
        fps: Int = 30,
        maxPendingAdmissions: Int = VideoAssetWriter.defaultMaxPendingAdmissions
    ) {
        self.backend = backend
        self.callbacks = callbacks
        self.finishTimeout = finishTimeout
        self.maxPendingAdmissions = max(1, maxPendingAdmissions)
        timeline = RecordingTimeline(fps: fps)
        queue = DispatchQueue(label: queueLabel)
        self.timeoutScheduler = timeoutScheduler ?? { delay, work in
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    static func videoSettings(width: Int, height: Int, fps: Int) -> [String: Any] {
        // ~0.12 bits/pixel/frame keeps sharp screen text legible without unbounded Retina bitrates.
        let estimatedBitrate = Int(Double(width * height * fps) * 0.12)
        let bitrate = min(80_000_000, max(6_000_000, estimatedBitrate))
        return [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2
            ]
        ]
    }

    func append(sampleBuffer: CMSampleBuffer, status: RecordingFrameStatus) {
        let admitted: Bool = admissionLock.withLock {
            guard pendingAdmissionCount < maxPendingAdmissions else { return false }
            pendingAdmissionCount += 1
            return true
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard admitted else {
            let duration = CMSampleBufferGetDuration(sampleBuffer)
            queue.async { [self] in
                guard !isCancelled, !isFinishing, !finishCompleted else { return }
                timeline.recordNonAppend(
                    decision: .dropBackpressure,
                    pts: pts,
                    status: status,
                    duration: duration
                )
                recordBackpressureDrop(at: pts.seconds)
            }
            return
        }
        let boxed = SendableSampleBuffer(sampleBuffer: sampleBuffer)
        queue.async { [self] in
            defer { admissionLock.withLock { pendingAdmissionCount -= 1 } }
            processFrame(boxed, status: status, pts: pts)
        }
    }

    func finish(completion: @escaping @Sendable (Result<VideoWriterSummary, Error>) -> Void) {
        queue.async { [self] in
            if finishCompleted, let finishResult {
                completion(finishResult)
                return
            }
            if isCancelled {
                completion(.failure(VideoAssetWriterError.cancelled))
                return
            }
            if isFinishing {
                finishCompletions.append(completion)
                return
            }
            isFinishing = true
            finishCompletions.append(completion)
            guard sessionStarted else {
                backend.cancelWriting()
                completeFinish(.success(makeSummary()))
                return
            }
            if let endTime = timeline.sessionEndTime {
                backend.endSession(atSourceTime: endTime)
            }
            updateSnapshot()
            backend.finishWriting { [weak self] result in
                self?.finishCallbackCompleted(result)
            }
            timeoutScheduler(finishTimeout) { [weak self] in
                self?.handleFinishTimeout()
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            guard !isCancelled else { return }
            isCancelled = true
            backend.cancelWriting()
            finishCompleted = true
            finishResult = .failure(VideoAssetWriterError.cancelled)
            let pending = finishCompletions
            finishCompletions.removeAll()
            for completion in pending { completion(.failure(VideoAssetWriterError.cancelled)) }
        }
    }

    func currentSummary() async -> VideoWriterSummary {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                continuation.resume(returning: makeSummary())
            }
        }
    }

    private func processFrame(
        _ boxed: SendableSampleBuffer,
        status: RecordingFrameStatus,
        pts: CMTime
    ) {
        guard !isCancelled, !isFinishing, !finishCompleted, !didNotifyFailure else { return }
        let ready = backend.isReadyForMoreMediaData
        let decision = timeline.decision(for: pts, status: status, inputReady: ready)
        let duration = CMSampleBufferGetDuration(boxed.sampleBuffer)
        switch decision {
        case .append:
            if !sessionStarted {
                guard backend.startWriting() else {
                    notifyFailure(VideoAssetWriterError.startWritingFailed)
                    return
                }
                backend.startSession(atSourceTime: pts)
                sessionStarted = true
            }
            guard backend.append(boxed.sampleBuffer) else {
                notifyFailure(VideoAssetWriterError.appendFailed)
                return
            }
            timeline.recordAppended(pts: pts, duration: duration)
            updateSnapshot()
            if timeline.appendedFrameCount == 1 {
                callbacks.onFirstFrameAppended()
            }
        case .dropBackpressure:
            timeline.recordNonAppend(decision: decision, pts: pts, status: status, duration: duration)
            recordBackpressureDrop(at: pts.seconds)
        case .ignoreNonContent, .dropInvalidTimestamp, .dropNonMonotonic:
            timeline.recordNonAppend(decision: decision, pts: pts, status: status, duration: duration)
            updateSnapshot()
        }
    }

    private func recordBackpressureDrop(at seconds: TimeInterval) {
        updateSnapshot()
        let cutoff = seconds - Self.dropWindowSeconds
        backpressureDropTimestamps.removeAll { $0 < cutoff }
        backpressureDropTimestamps.append(seconds)
        if backpressureDropTimestamps.count > Self.dropWarningThreshold, !didEmitDropWarning {
            didEmitDropWarning = true
            callbacks.onDropWarning(backpressureDropTimestamps.count)
        }
    }

    private func notifyFailure(_ error: Error) {
        guard !didNotifyFailure, !isCancelled, !finishCompleted else { return }
        didNotifyFailure = true
        updateSnapshot()
        callbacks.onFailure(error)
    }

    private func finishCallbackCompleted(_ result: Result<Void, Error>) {
        queue.async { [self] in
            guard !isCancelled, !finishCompleted else { return }
            switch result {
            case .success:
                completeFinish(.success(makeSummary()))
            case let .failure(error):
                backend.cancelWriting()
                completeFinish(.failure(error))
            }
        }
    }

    private func handleFinishTimeout() {
        queue.async { [self] in
            guard isFinishing, !finishCompleted, !isCancelled else { return }
            backend.cancelWriting()
            completeFinish(.failure(VideoAssetWriterError.finishTimedOut))
        }
    }

    private func completeFinish(_ result: Result<VideoWriterSummary, Error>) {
        finishCompleted = true
        finishResult = result
        let pending = finishCompletions
        finishCompletions.removeAll()
        for completion in pending { completion(result) }
    }

    private func makeSummary() -> VideoWriterSummary {
        VideoWriterSummary(
            appendedFrameCount: timeline.appendedFrameCount,
            droppedFrameCount: timeline.droppedFrameCount,
            durationSeconds: timeline.durationSeconds
        )
    }

    private func updateSnapshot() {
        let value = makeSummary()
        snapshotLock.withLock { snapshot = value }
    }
}
