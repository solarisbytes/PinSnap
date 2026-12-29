import CoreMedia
import Foundation

enum RecordingFrameStatus: Equatable, Sendable {
    case complete
    case idle
    case started
    case blank
    case stopped
    case other
}

enum RecordingTimelineDecision: Equatable, Sendable {
    case append
    case ignoreNonContent
    case dropInvalidTimestamp
    case dropNonMonotonic
    case dropBackpressure
}

/// Pure PTS/timeline tracker. Only monotonic complete frames are appended; idle frames only advance the observed
/// tail timestamp so a static trailing interval is preserved via endSession(atSourceTime:).
struct RecordingTimeline: Equatable, Sendable {
    let fps: Int
    private(set) var hasStartedSession = false
    private(set) var firstAppendedPTS: CMTime?
    private(set) var lastAppendedPTS: CMTime?
    private(set) var lastObservedSampleTime: CMTime?
    private(set) var lastObservedEndTime: CMTime?
    private(set) var appendedFrameCount = 0
    private(set) var droppedFrameCount = 0

    init(fps: Int = 30) {
        self.fps = max(1, fps)
    }

    static func isUsableTimestamp(_ time: CMTime) -> Bool {
        time.isValid && time.isNumeric && time.seconds.isFinite
    }

    func decision(
        for pts: CMTime,
        status: RecordingFrameStatus,
        inputReady: Bool = true
    ) -> RecordingTimelineDecision {
        guard Self.isUsableTimestamp(pts) else {
            return status == .complete ? .dropInvalidTimestamp : .ignoreNonContent
        }
        guard status == .complete else { return .ignoreNonContent }
        if let lastAppendedPTS, CMTimeCompare(pts, lastAppendedPTS) <= 0 {
            return .dropNonMonotonic
        }
        guard inputReady else { return .dropBackpressure }
        return .append
    }

    mutating func recordNonAppend(
        decision: RecordingTimelineDecision,
        pts: CMTime,
        status: RecordingFrameStatus,
        duration: CMTime = .invalid
    ) {
        guard decision != .append else { return }
        recordObserved(pts: pts, status: status, duration: duration)
        if decision != .ignoreNonContent { droppedFrameCount += 1 }
    }

    mutating func recordAppended(pts: CMTime, duration: CMTime = .invalid) {
        if !hasStartedSession {
            hasStartedSession = true
            firstAppendedPTS = pts
        }
        recordObserved(pts: pts, status: .complete, duration: duration)
        lastAppendedPTS = pts
        appendedFrameCount += 1
    }

    mutating func evaluate(
        pts: CMTime,
        status: RecordingFrameStatus,
        inputReady: Bool = true,
        duration: CMTime = .invalid
    ) -> RecordingTimelineDecision {
        let outcome = decision(for: pts, status: status, inputReady: inputReady)
        if outcome == .append {
            recordAppended(pts: pts, duration: duration)
        } else {
            recordNonAppend(decision: outcome, pts: pts, status: status, duration: duration)
        }
        return outcome
    }

    private mutating func recordObserved(
        pts: CMTime,
        status: RecordingFrameStatus,
        duration: CMTime
    ) {
        guard status == .complete || status == .idle, Self.isUsableTimestamp(pts) else { return }
        if lastObservedSampleTime == nil || CMTimeCompare(pts, lastObservedSampleTime ?? .zero) > 0 {
            lastObservedSampleTime = pts
        }
        if status == .complete {
            let frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
            let sampleDuration = Self.isUsableTimestamp(duration) && CMTimeCompare(duration, .zero) > 0
                ? duration
                : frameDuration
            let sampleEnd = CMTimeAdd(pts, sampleDuration)
            if lastObservedEndTime == nil || CMTimeCompare(sampleEnd, lastObservedEndTime ?? .zero) > 0 {
                lastObservedEndTime = sampleEnd
            }
        }
    }

    var sessionEndTime: CMTime? {
        guard let start = firstAppendedPTS else { return nil }
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        var end = CMTimeAdd(start, frameDuration)
        if let lastAppendedPTS {
            let appendedEnd = CMTimeAdd(lastAppendedPTS, frameDuration)
            if CMTimeCompare(appendedEnd, end) > 0 { end = appendedEnd }
        }
        if let sampleEnd = lastObservedEndTime, CMTimeCompare(sampleEnd, end) > 0 {
            end = sampleEnd
        }
        if let observed = lastObservedSampleTime, CMTimeCompare(observed, end) > 0 {
            end = observed
        }
        return end
    }

    var durationSeconds: TimeInterval {
        guard let start = firstAppendedPTS, let end = sessionEndTime else { return 0 }
        return max(0, end.seconds - start.seconds)
    }
}
