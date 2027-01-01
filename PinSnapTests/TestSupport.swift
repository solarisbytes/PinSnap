import AppKit
import Foundation

final class TestLockBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    func get() -> Value { lock.withLock { stored } }

    func update<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&stored) } }
}

final class TestSemaphoreGate: @unchecked Sendable {
    private let startedFlag = TestLockBox(false)
    private let releaseSemaphore = DispatchSemaphore(value: 0)

    func markStarted() { startedFlag.update { $0 = true } }

    func hasStarted() -> Bool { startedFlag.get() }

    func waitUntilReleased() {
        _ = releaseSemaphore.wait(timeout: .now() + 5)
    }

    func release() { releaseSemaphore.signal() }
}

actor AsyncTestLatch {
    private var signaled = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if signaled { return }
        await withCheckedContinuation { continuation in
            if signaled {
                continuation.resume()
            } else {
                continuations.append(continuation)
            }
        }
    }

    func signal() {
        signaled = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}

@MainActor
func waitUntilMainActor(
    timeoutSeconds: Int = 5,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(timeoutSeconds))
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        await Task.yield()
    }
    return true
}
