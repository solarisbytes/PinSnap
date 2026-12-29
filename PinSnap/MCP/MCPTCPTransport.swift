import Foundation
import Network
import os

/// Production Network.framework loopback-only listener bound to 127.0.0.1 via requiredLocalEndpoint.
/// No Bonjour service name is set and includePeerToPeer is false.
final class NWMCPSocketListener: MCPSocketListener {
    private struct ListenerBox {
        var listener: NWListener?
        var startResolved = false
        var stopped = false
        var stopContinuations: [CheckedContinuation<Void, Never>] = []
    }

    private let requestedPort: Int
    private let queue = DispatchQueue(label: "io.github.solarisbytes.PinSnap.mcp.listener")
    private let box = OSAllocatedUnfairLock(initialState: ListenerBox())

    init(port: Int) {
        requestedPort = port
    }

    func start(
        onConnection: @escaping @Sendable (any MCPSocketConnection) -> Void,
        onEvent: @escaping @Sendable (MCPSocketListenerEvent) -> Void
    ) async throws -> UInt16 {
        let portNumber = requestedPort >= 0 && requestedPort <= 65535 ? requestedPort : 43789
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(portNumber)) else {
            throw MCPSocketBindError.bindFailed
        }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: nwPort
        )
        params.allowLocalEndpointReuse = true
        params.includePeerToPeer = false

        let listener = try NWListener(using: params)
        box.withLock { $0.listener = listener }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener else { return }
                handleListenerState(
                    state,
                    listener: listener,
                    continuation: continuation,
                    onEvent: onEvent
                )
            }
            let dispatchQueue = queue
            listener.newConnectionHandler = { connection in
                onConnection(NWMCPSocketConnection(connection: connection, queue: dispatchQueue))
            }
            listener.start(queue: queue)
        }
    }

    private func handleListenerState(
        _ state: NWListener.State,
        listener: NWListener,
        continuation: CheckedContinuation<UInt16, Error>,
        onEvent: @escaping @Sendable (MCPSocketListenerEvent) -> Void
    ) {
        switch state {
        case .ready:
            guard let bound = listener.port?.rawValue, markStartResolved() else { return }
            onEvent(.ready(boundPort: bound))
            continuation.resume(returning: bound)
        case let .failed(error):
            let bindError = Self.mapError(error)
            if markStartResolved() {
                listener.cancel()
                continuation.resume(throwing: bindError)
            } else {
                onEvent(.failed(bindError))
            }
        case .cancelled:
            if markStartResolved() {
                continuation.resume(throwing: MCPSocketBindError.bindFailed)
            }
            let waiters = box.withLock { current -> [CheckedContinuation<Void, Never>] in
                current.stopped = true
                current.listener = nil
                let values = current.stopContinuations
                current.stopContinuations.removeAll()
                return values
            }
            for waiter in waiters { waiter.resume() }
        default:
            break
        }
    }

    private func markStartResolved() -> Bool {
        box.withLock { current in
            guard !current.startResolved else { return false }
            current.startResolved = true
            return true
        }
    }

    func stop() {
        let listener = box.withLock { current -> NWListener? in
            if current.stopped { return nil }
            return current.listener
        }
        listener?.newConnectionHandler = nil
        listener?.cancel()
    }

    func waitUntilStopped() async {
        await withCheckedContinuation { continuation in
            let alreadyStopped = box.withLock { current -> Bool in
                if current.stopped { return true }
                current.stopContinuations.append(continuation)
                return false
            }
            if alreadyStopped { continuation.resume() }
        }
    }

    private static func mapError(_ error: NWError) -> MCPSocketBindError {
        if case let .posix(code) = error, code == .EADDRINUSE {
            return .portInUse
        }
        return .bindFailed
    }
}

final class NWMCPSocketConnection: MCPSocketConnection {
    private struct CallbackBox {
        var onBytes: (@Sendable (Data) -> Bool)?
        var onClosed: (@Sendable () -> Void)?
        var readingStopped = false
    }

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let callbacks = OSAllocatedUnfairLock(initialState: CallbackBox())

    init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func start(
        onBytes: @escaping @Sendable (Data) -> Bool,
        onClosed: @escaping @Sendable () -> Void
    ) {
        callbacks.withLock {
            $0.onBytes = onBytes
            $0.onClosed = onClosed
        }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.notifyClosed()
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveNext()
    }

    func sendAndClose(_ data: Data, completion: (@Sendable () -> Void)?) {
        callbacks.withLock { $0.readingStopped = true }
        let connection = connection
        connection.send(
            content: data,
            contentContext: .defaultMessage,
            isComplete: true,
            completion: .contentProcessed { _ in
                connection.cancel()
                completion?()
            }
        )
    }

    func cancel() {
        callbacks.withLock { $0.readingStopped = true }
        connection.cancel()
    }

    private func receiveNext() {
        let shouldRead = callbacks.withLock { box -> Bool in
            !box.readingStopped && box.onBytes != nil
        }
        guard shouldRead else { return }
        connection
            .receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, isComplete, error in
                guard let self else { return }
                if let data, !data.isEmpty {
                    guard handleIncoming(data) else { return }
                }
                if error != nil {
                    notifyClosed()
                    connection.cancel()
                    return
                }
                if isComplete {
                    // Peer half-closed write side: stop reading without cancelling socket so full response can send.
                    callbacks.withLock { $0.readingStopped = true }
                    return
                }
                receiveNext()
            }
    }

    private func handleIncoming(_ data: Data) -> Bool {
        let callback = callbacks.withLock { box -> (@Sendable (Data) -> Bool)? in
            box.onBytes
        }
        guard let callback else { return false }
        let keepReading = callback(data)
        if !keepReading {
            callbacks.withLock { $0.readingStopped = true }
        }
        return keepReading
    }

    private func notifyClosed() {
        let onClosed = callbacks.withLock { box -> (@Sendable () -> Void)? in
            guard box.onClosed != nil else { return nil }
            let callback = box.onClosed
            box.onClosed = nil
            box.onBytes = nil
            box.readingStopped = true
            return callback
        }
        onClosed?()
    }
}
