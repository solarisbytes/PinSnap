import Foundation
import os

protocol MCPSocketConnection: AnyObject, Sendable {
    /// onBytes returns true to continue issuing receive calls, false to stop reading request bytes immediately.
    func start(onBytes: @escaping @Sendable (Data) -> Bool, onClosed: @escaping @Sendable () -> Void)
    func sendAndClose(_ data: Data, completion: (@Sendable () -> Void)?)
    func cancel()
}

enum MCPSocketListenerEvent: Sendable {
    case ready(boundPort: UInt16)
    case failed(MCPSocketBindError)
    case cancelled
}

protocol MCPSocketListener: AnyObject, Sendable {
    func start(
        onConnection: @escaping @Sendable (any MCPSocketConnection) -> Void,
        onEvent: @escaping @Sendable (MCPSocketListenerEvent) -> Void
    ) async throws -> UInt16

    func stop()

    /// Awaits actual socket teardown after stop() so rapid same-port rebind never races EADDRINUSE.
    func waitUntilStopped() async
}

extension MCPSocketListener {
    func waitUntilStopped() async {}
}

enum MCPSocketBindError: Error, Equatable, Sendable {
    case portInUse
    case bindFailed
}

/// Socket-level connection registry, Stage 1 32-connection cap, and 10-second header/body read deadline.
/// All mutable state lives inside OSAllocatedUnfairLock; parser and processor are pure/injected.
final class MCPSocketServer: Sendable {
    static let maxOpenConnections = 32
    static let defaultReadTimeout: TimeInterval = 10

    private struct Slot {
        let connection: any MCPSocketConnection
        var parser = MCPHTTPParser()
        var finished = false
        var timeoutHandle: (any MCPTaskCancellable)?
    }

    private struct State {
        var slots: [UUID: Slot] = [:]
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())
    private let processor: MCPRequestProcessor
    private let readTimeoutScheduler: any MCPTimeoutScheduling
    private let readTimeoutSeconds: TimeInterval
    private let boundPortProvider: @Sendable () -> UInt16

    init(
        processor: MCPRequestProcessor,
        readTimeoutScheduler: any MCPTimeoutScheduling = MCPRealTimeoutScheduler(),
        readTimeoutSeconds: TimeInterval = MCPSocketServer.defaultReadTimeout,
        boundPortProvider: @escaping @Sendable () -> UInt16
    ) {
        self.processor = processor
        self.readTimeoutScheduler = readTimeoutScheduler
        self.readTimeoutSeconds = readTimeoutSeconds
        self.boundPortProvider = boundPortProvider
    }

    func openConnectionCount() -> Int {
        storage.withLock { $0.slots.count }
    }

    /// Stage 1: admits up to 32 open connections; the 33rd is cancelled immediately with 0 response bytes.
    func admit(_ connection: any MCPSocketConnection) {
        let id = UUID()
        let admitted = storage.withLock { state -> Bool in
            guard state.slots.count < Self.maxOpenConnections else { return false }
            state.slots[id] = Slot(connection: connection)
            return true
        }
        guard admitted else {
            connection.cancel()
            return
        }

        let timeoutHandle = readTimeoutScheduler.schedule(after: readTimeoutSeconds) { [weak self] in
            self?.handleReadTimeout(id: id)
        }
        let attached = storage.withLock { state -> Bool in
            guard var slot = state.slots[id], !slot.finished else { return false }
            slot.timeoutHandle = timeoutHandle
            state.slots[id] = slot
            return true
        }
        guard attached else {
            timeoutHandle.cancel()
            return
        }

        connection.start(
            onBytes: { [weak self] data in self?.receive(data, for: id) ?? false },
            onClosed: { [weak self] in self?.connectionClosed(id: id) }
        )
    }

    /// Synchronously cancels every open TCP connection and read timer (used by stop and app termination).
    func cancelAllConnectionsSync() {
        let snapshot = storage.withLock { state -> [Slot] in
            let values = Array(state.slots.values)
            state.slots.removeAll()
            return values
        }
        for slot in snapshot {
            slot.timeoutHandle?.cancel()
            slot.connection.cancel()
        }
    }

    private func receive(_ data: Data, for id: UUID) -> Bool {
        let result: MCPHTTPParser.ParseState? = storage.withLock { state in
            guard var slot = state.slots[id], !slot.finished else { return nil }
            let next = slot.parser.feed(data)
            state.slots[id] = slot
            return next
        }
        guard let result else { return false }
        switch result {
        case .incomplete:
            return true
        case let .failed(status, _):
            finishSlotReadPhase(id: id)
            sendResponse(MCPHTTPResponse.errorStatus(status), to: id)
            return false
        case let .complete(request):
            finishSlotReadPhase(id: id)
            let port = boundPortProvider()
            let processor = processor
            Task { [weak self] in
                let response = await processor.handle(request: request, boundPort: port)
                self?.sendResponse(response, to: id)
            }
            return false
        }
    }

    /// Cancels the 10s read deadline as soon as full request body is parsed; never cancels slow tools.
    private func finishSlotReadPhase(id: UUID) {
        let handle = storage.withLock { state -> (any MCPTaskCancellable)? in
            guard var slot = state.slots[id] else { return nil }
            slot.finished = true
            let timer = slot.timeoutHandle
            slot.timeoutHandle = nil
            state.slots[id] = slot
            return timer
        }
        handle?.cancel()
    }

    private func handleReadTimeout(id: UUID) {
        let slot = storage.withLock { state -> Slot? in
            guard let slot = state.slots[id], !slot.finished else { return nil }
            state.slots.removeValue(forKey: id)
            return slot
        }
        slot?.connection.cancel()
    }

    private func connectionClosed(id: UUID) {
        removeConnection(id: id)
    }

    private func sendResponse(_ response: MCPHTTPResponse, to id: UUID) {
        let connection = storage.withLock { state -> (any MCPSocketConnection)? in
            state.slots[id]?.connection
        }
        guard let connection else { return }
        let data = response.serializedData()
        connection.sendAndClose(data) { [weak self] in
            self?.removeConnection(id: id)
        }
    }

    private func removeConnection(id: UUID) {
        let timer = storage.withLock { state -> (any MCPTaskCancellable)? in
            let timer = state.slots[id]?.timeoutHandle
            state.slots.removeValue(forKey: id)
            return timer
        }
        timer?.cancel()
    }
}
