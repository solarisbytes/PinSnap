import Foundation
import os

protocol MCPTaskCancellable: Sendable {
    func cancel()
}

protocol MCPTimeoutScheduling: Sendable {
    func schedule(after seconds: TimeInterval, operation: @escaping @Sendable () -> Void) -> any MCPTaskCancellable
}

private final class MCPRealTimeoutHandle: MCPTaskCancellable {
    private let storage = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    func attach(_ task: Task<Void, Never>) {
        storage.withLock { current in
            current = task
        }
    }

    func cancel() {
        let task = storage.withLock { current -> Task<Void, Never>? in
            let value = current
            current = nil
            return value
        }
        task?.cancel()
    }
}

struct MCPRealTimeoutScheduler: MCPTimeoutScheduling {
    func schedule(after seconds: TimeInterval, operation: @escaping @Sendable () -> Void) -> any MCPTaskCancellable {
        let handle = MCPRealTimeoutHandle()
        let task = Task.detached(priority: .userInitiated) {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            operation()
        }
        handle.attach(task)
        return handle
    }
}
