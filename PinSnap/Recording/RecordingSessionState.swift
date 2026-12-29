import Foundation

enum RecordingInterruptionReason: Equatable, Sendable {
    case systemStoppedStream
    case permissionRevoked
    case displayDisconnected
    case writerFailed
    case cancelledByUser
    case budgetReached
    case failed
}

enum RecordingSessionState: Equatable, Sendable {
    case idle
    case preparing
    case recording
    case stopping
    case cancelling
    case finished
    case interrupted(RecordingInterruptionReason)

    var acceptsNewSession: Bool {
        switch self {
        case .idle, .finished, .interrupted:
            true
        case .preparing, .recording, .stopping, .cancelling:
            false
        }
    }
}

/// Pure M1 session state machine. M2 pause transitions are intentionally omitted.
/// Policy: Stop during preparation transitions to stopping (zero committed frames); once stopping is committed,
/// repeated Stop/Cancel are idempotent no-ops so an in-flight save is never double-finished or half-cancelled.
struct RecordingSessionMachine: Equatable, Sendable {
    private(set) var state: RecordingSessionState = .idle
    private(set) var generation: UInt64 = 0

    mutating func beginPreparation() -> UInt64? {
        guard state.acceptsNewSession else { return nil }
        generation &+= 1
        state = .preparing
        return generation
    }

    @discardableResult
    mutating func markRecording(generation expected: UInt64) -> Bool {
        guard expected == generation, state == .preparing else { return false }
        state = .recording
        return true
    }

    @discardableResult
    mutating func requestStop(generation expected: UInt64) -> Bool {
        guard expected == generation else { return false }
        switch state {
        case .recording, .preparing:
            state = .stopping
            return true
        case .idle, .stopping, .cancelling, .finished, .interrupted:
            return false
        }
    }

    @discardableResult
    mutating func requestCancel(generation expected: UInt64) -> Bool {
        guard expected == generation else { return false }
        switch state {
        case .preparing, .recording:
            state = .cancelling
            return true
        case .cancelling, .stopping, .idle, .finished, .interrupted:
            return false
        }
    }

    @discardableResult
    mutating func markFinished(generation expected: UInt64) -> Bool {
        guard expected == generation, state == .stopping else { return false }
        state = .finished
        return true
    }

    @discardableResult
    mutating func markInterrupted(
        _ reason: RecordingInterruptionReason,
        generation expected: UInt64
    ) -> Bool {
        guard expected == generation, state == .preparing || state == .recording || state == .stopping else {
            return false
        }
        state = .interrupted(reason)
        return true
    }

    func isCurrent(_ expected: UInt64) -> Bool {
        generation == expected
    }

    mutating func resetToIdle() {
        state = .idle
        generation &+= 1
    }
}
