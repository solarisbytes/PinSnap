import Darwin
import Foundation

nonisolated enum UpdateToolRunError: Error, Equatable {
    case timedOut
    case launchFailed
}

/// Terminates the child process when a fixed-absolute-path tool times out or the parent task is canceled; state is
/// modified only under NSLock and the continuation resumes at most once.
private final nonisolated class ToolRunState: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var continuation: CheckedContinuation<Int32, Error>?
    private var timeoutWorkItem: DispatchWorkItem?
    private var completed = false
    private var cancelled = false
    private var timedOut = false
    private let timeout: TimeInterval

    init(timeout: TimeInterval) {
        self.timeout = timeout
    }

    func run(
        executable: String,
        arguments: [String],
        onStarted: (@Sendable () -> Void)?,
        continuation: CheckedContinuation<Int32, Error>
    ) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] finishedProcess in
            self?.finish(status: finishedProcess.terminationStatus)
        }

        lock.lock()
        self.process = process
        self.continuation = continuation
        let alreadyCancelled = cancelled || timedOut
        lock.unlock()
        if alreadyCancelled {
            finish(error: CancellationError())
            return
        }

        do {
            try process.run()
        } catch {
            finish(error: UpdateToolRunError.launchFailed)
            return
        }

        let shouldKillNow: Bool = lock.withLock {
            guard !completed else { return false }
            if cancelled || timedOut { return true }
            let workItem = DispatchWorkItem { [weak self] in self?.handleTimeout() }
            timeoutWorkItem = workItem
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: workItem)
            return false
        }
        if shouldKillNow { kill(process.processIdentifier, SIGKILL) }
        onStarted?()
    }

    func cancel() {
        terminateChild(markCancelled: true)
    }

    private func handleTimeout() {
        terminateChild(markCancelled: false)
    }

    private func terminateChild(markCancelled: Bool) {
        let pid: pid_t? = lock.withLock {
            guard !completed else { return nil }
            if markCancelled { cancelled = true } else { timedOut = true }
            return process?.isRunning == true ? process?.processIdentifier : nil
        }
        if let pid { kill(pid, SIGKILL) }
    }

    private func finish(status: Int32) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let continuation = continuation
        self.continuation = nil
        let timeoutWork = timeoutWorkItem
        timeoutWorkItem = nil
        let wasCancelled = cancelled
        let didTimeOut = timedOut
        lock.unlock()

        timeoutWork?.cancel()
        if wasCancelled {
            continuation?.resume(throwing: CancellationError())
        } else if didTimeOut {
            continuation?.resume(throwing: UpdateToolRunError.timedOut)
        } else {
            continuation?.resume(returning: status)
        }
    }

    private func finish(error: Error) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let continuation = continuation
        self.continuation = nil
        let timeoutWork = timeoutWorkItem
        timeoutWorkItem = nil
        lock.unlock()

        timeoutWork?.cancel()
        continuation?.resume(throwing: error)
    }
}

nonisolated enum UpdateToolRunner {
    static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        onStarted: (@Sendable () -> Void)? = nil
    ) async throws -> Int32 {
        let state = ToolRunState(timeout: timeout)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.run(
                    executable: executable,
                    arguments: arguments,
                    onStarted: onStarted,
                    continuation: continuation
                )
            }
        } onCancel: {
            state.cancel()
        }
    }
}
