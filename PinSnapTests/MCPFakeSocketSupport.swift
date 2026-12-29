import Foundation
import os
@testable import PinSnap

final class FakeListenerLog: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [String]())
    func append(_ value: String) { storage.withLock { $0.append(value) } }
    var entries: [String] { storage.withLock { $0 } }
}

final class FakeMCPSocketListener: MCPSocketListener {
    private struct State {
        var startCount = 0
        var stopCount = 0
        var onConnection: (@Sendable (any MCPSocketConnection) -> Void)?
        var onEvent: (@Sendable (MCPSocketListenerEvent) -> Void)?
    }

    let port: Int
    let log: FakeListenerLog
    private let resolvedBoundPort: UInt16
    private let storage = OSAllocatedUnfairLock(initialState: State())
    private let failureStorage = OSAllocatedUnfairLock<MCPSocketBindError?>(initialState: nil)

    init(port: Int, log: FakeListenerLog, boundPort: UInt16? = nil) {
        self.port = port
        self.log = log
        resolvedBoundPort = boundPort ?? UInt16(exactly: port) ?? 43789
    }

    func setStartFailure(_ failure: MCPSocketBindError?) {
        failureStorage.withLock { $0 = failure }
    }

    var startCount: Int { storage.withLock { $0.startCount } }
    var stopCount: Int { storage.withLock { $0.stopCount } }

    func start(
        onConnection: @escaping @Sendable (any MCPSocketConnection) -> Void,
        onEvent: @escaping @Sendable (MCPSocketListenerEvent) -> Void
    ) async throws -> UInt16 {
        storage.withLock { current in
            current.startCount += 1
            current.onConnection = onConnection
            current.onEvent = onEvent
        }
        log.append("start(\(port))")
        if let failure = failureStorage.withLock({ $0 }) { throw failure }
        return resolvedBoundPort
    }

    func stop() {
        storage.withLock { $0.stopCount += 1 }
        log.append("stop(\(port))")
    }

    func emitConnection(_ connection: FakeMCPSocketConnection) {
        let handler = storage.withLock { $0.onConnection }
        handler?(connection)
    }

    func emitFailed(_ error: MCPSocketBindError = .bindFailed) {
        emitEvent(.failed(error))
    }

    func emitEvent(_ event: MCPSocketListenerEvent) {
        let handler = storage.withLock { $0.onEvent }
        handler?(event)
    }
}

final class FakeMCPSocketConnection: MCPSocketConnection {
    private struct State {
        var onBytes: (@Sendable (Data) -> Bool)?
        var onClosed: (@Sendable () -> Void)?
        var sent: [Data] = []
        var cancelCount = 0
        var sendCount = 0
        var pendingCompletions: [@Sendable () -> Void] = []
        var holdCompletion = false
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())
    var holdCompletion: Bool {
        get { storage.withLock { $0.holdCompletion } }
        set { storage.withLock { $0.holdCompletion = newValue } }
    }

    var cancelCount: Int { storage.withLock { $0.cancelCount } }
    var sendCount: Int { storage.withLock { $0.sendCount } }
    var sentData: Data { storage.withLock { $0.sent.reduce(Data(), +) } }

    func start(
        onBytes: @escaping @Sendable (Data) -> Bool,
        onClosed: @escaping @Sendable () -> Void
    ) {
        storage.withLock { $0.onBytes = onBytes; $0.onClosed = onClosed }
    }

    @discardableResult
    func feed(_ data: Data) -> Bool {
        let callback = storage.withLock { $0.onBytes }
        return callback?(data) ?? false
    }

    func simulateClose() {
        let callback = storage.withLock { $0.onClosed }
        callback?()
    }

    func sendAndClose(_ data: Data, completion: (@Sendable () -> Void)?) {
        let deferred = storage.withLock { current -> (@Sendable () -> Void)? in
            current.sent.append(data)
            current.sendCount += 1
            if current.holdCompletion, let completion {
                current.pendingCompletions.append(completion)
                return nil
            }
            return completion
        }
        deferred?()
    }

    func completePendingSends() {
        let pending = storage.withLock { current -> [@Sendable () -> Void] in
            let values = current.pendingCompletions
            current.pendingCompletions.removeAll()
            return values
        }
        for callback in pending { callback() }
    }

    func cancel() {
        storage.withLock { $0.cancelCount += 1 }
    }
}
