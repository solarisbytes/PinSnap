import Foundation
import os
import Security

enum MCPStartupError: Error, Equatable, Sendable {
    case keychainUnavailable(OSStatus)
    case tokenGenerationFailed
    case portInUse
    case bindFailed
}

enum MCPServerState: Equatable, Sendable {
    case stopped
    case starting
    case running(port: UInt16)
    case failed(MCPStartupError)
}

private struct MCPTeardownHandles: Sendable {
    var listener: (any MCPSocketListener)?
    var server: MCPSocketServer?
}

struct MCPControllerStatusSnapshot: Equatable, Sendable {
    let state: MCPServerState
    let configuredPort: Int
}

/// Serializes MCP lifecycle, token caching/rotation, and session/worker teardown off the MainActor.
/// Keychain SecItem* calls run only here (once per start load and explicit rotation/copy-config), never per request.
actor MCPServerController {
    private let tokenStore: any MCPTokenStoring
    private let tokenGenerator: @Sendable () throws -> String
    private let sessionRegistry: MCPSessionRegistry
    private let toolExecutor: any MCPToolExecuting
    private let makeListener: @Sendable (Int) -> any MCPSocketListener
    private let readTimeoutScheduler: any MCPTimeoutScheduling
    private let captureScreenEmitsStructured: Bool

    private let tokenBox = MCPTokenBox()
    private let boundPortBox = OSAllocatedUnfairLock(initialState: UInt16(0))
    private let teardownBox = OSAllocatedUnfairLock(initialState: MCPTeardownHandles())

    private(set) var state: MCPServerState = .stopped
    private var configuredPort: Int
    private var hasLoadedTokenInMemory = false
    private var generation = 0
    private var desiredEnabled = false
    private var intentGeneration = 0
    private var settledGeneration = 0
    private var stepToken = 0
    private var isReconciling = false
    private var listenerActive = false
    private(set) var currentListenerToken: UUID?
    private var intentWaiters: [(generation: Int, continuation: CheckedContinuation<Void, Never>)] = []

    var onStateChange: (@Sendable (MCPServerState) -> Void)?

    init(
        tokenStore: any MCPTokenStoring,
        configuredPort: Int = MCPPreferences.defaultPort,
        sessionRegistry: MCPSessionRegistry = MCPSessionRegistry(),
        toolExecutor: any MCPToolExecuting,
        makeListener: @escaping @Sendable (Int) -> any MCPSocketListener,
        tokenGenerator: @escaping @Sendable () throws -> String = { try MCPAuth.generateToken() },
        readTimeoutScheduler: any MCPTimeoutScheduling = MCPRealTimeoutScheduler(),
        captureScreenEmitsStructured: Bool = MCPToolCatalog.captureScreenEmitsStructuredContent,
        onStateChange: (@Sendable (MCPServerState) -> Void)? = nil
    ) {
        self.tokenStore = tokenStore
        self.tokenGenerator = tokenGenerator
        self.configuredPort = MCPPreferences.normalizedPort(configuredPort)
        self.sessionRegistry = sessionRegistry
        self.toolExecutor = toolExecutor
        self.makeListener = makeListener
        self.readTimeoutScheduler = readTimeoutScheduler
        self.captureScreenEmitsStructured = captureScreenEmitsStructured
        self.onStateChange = onStateChange
    }

    func currentState() -> MCPServerState { state }

    func currentConfiguredPort() -> Int { configuredPort }

    func statusSnapshot() -> MCPControllerStatusSnapshot { MCPControllerStatusSnapshot(
        state: state,
        configuredPort: configuredPort
    ) }

    func start() async { await applyConfiguration(enabled: true, port: configuredPort) }

    /// Single serialized entry point for enable/disable/port intents. Later intents supersede in-flight
    /// post-await tails via monotonic stepToken while the single reconcile loop owns listener transitions.
    func applyConfiguration(enabled: Bool, port: Int) async {
        intentGeneration += 1
        let myGeneration = intentGeneration
        desiredEnabled = enabled
        configuredPort = MCPPreferences.normalizedPort(port)
        stepToken += 1
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            intentWaiters.append((myGeneration, continuation))
            if !isReconciling {
                isReconciling = true
                Task { [weak self] in await self?.reconcileLoop() }
            }
        }
    }

    private func reconcileLoop() async {
        while true {
            let targetGeneration = intentGeneration
            let targetEnabled = desiredEnabled
            let targetPort = configuredPort
            stepToken += 1
            let token = stepToken

            if targetEnabled {
                let alreadyRunningTarget: Bool = if case let .running(runningPort) = state {
                    Int(runningPort) == targetPort && listenerActive
                } else {
                    false
                }
                if !alreadyRunningTarget {
                    if listenerActive || state != .stopped {
                        await performStopStep(token: token)
                    }
                    if token == stepToken, desiredEnabled {
                        await performStartStep(port: targetPort, token: token)
                    }
                }
            } else if state != .stopped || listenerActive {
                await performStopStep(token: token)
            } else if token == stepToken {
                tokenBox.update("")
                hasLoadedTokenInMemory = false
            }

            settledGeneration = max(settledGeneration, targetGeneration)
            resumeIntentWaiters(upTo: settledGeneration)
            if settledGeneration >= intentGeneration {
                isReconciling = false
                return
            }
        }
    }

    private func resumeIntentWaiters(upTo generation: Int) {
        let ready = intentWaiters.filter { $0.generation <= generation }
        intentWaiters.removeAll { $0.generation <= generation }
        for waiter in ready { waiter.continuation.resume() }
    }

    private func performStartStep(port: Int, token: Int) async {
        guard token == stepToken else { return }
        configuredPort = port
        generation += 1
        let currentGeneration = generation
        setState(.starting)

        do {
            let tokenString = try loadOrCreateTokenForStart()
            guard token == stepToken else { return }
            tokenBox.update(tokenString)
            hasLoadedTokenInMemory = true
        } catch {
            guard token == stepToken else { return }
            setState(.failed(Self.mapTokenStartupError(error)))
            return
        }

        await bindListener(currentGeneration: currentGeneration, stepToken: token)
    }

    private func performStopStep(token: Int) async {
        generation += 1
        await teardownAndWait()
        await sessionRegistry.removeAllSessions()
        await toolExecutor.cancelAllActive()
        guard token == stepToken else { return }
        tokenBox.update("")
        hasLoadedTokenInMemory = false
        setState(.stopped)
    }

    private func bindListener(currentGeneration: Int, stepToken bindStepToken: Int) async {
        let listenerToken = UUID()
        let listener = makeListener(configuredPort)
        let processor = MCPRequestProcessor(
            tokenBox: tokenBox,
            sessionRegistry: sessionRegistry,
            toolExecutor: toolExecutor,
            captureScreenEmitsStructured: captureScreenEmitsStructured
        )
        let portBox = boundPortBox
        let server = MCPSocketServer(
            processor: processor,
            readTimeoutScheduler: readTimeoutScheduler,
            boundPortProvider: { portBox.withLock { $0 } }
        )
        activeHandles(listener: listener, server: server, listenerToken: listenerToken)

        do {
            let actualPort = try await listener.start(
                onConnection: { [weak server] connection in
                    server?.admit(connection)
                },
                onEvent: { [weak self] event in
                    Task { await self?.handleListenerEvent(event, listenerToken: listenerToken) }
                }
            )
            guard generation == currentGeneration, bindStepToken == stepToken,
                  currentListenerToken == listenerToken
            else {
                listener.stop()
                server.cancelAllConnectionsSync()
                clearActiveHandles()
                return
            }
            boundPortBox.withLock { $0 = actualPort }
            setState(.running(port: actualPort))
        } catch {
            guard generation == currentGeneration, bindStepToken == stepToken,
                  currentListenerToken == listenerToken else { return }
            listener.stop()
            server.cancelAllConnectionsSync()
            clearActiveHandles()
            setState(.failed(Self.mapStartupError(error)))
        }
    }

    func stop() async { await applyConfiguration(enabled: false, port: configuredPort) }

    func setEnabled(_ enabled: Bool) async { await applyConfiguration(enabled: enabled, port: configuredPort) }

    func applyPort(_ newPort: Int) async { await applyConfiguration(enabled: desiredEnabled, port: newPort) }

    /// Screen lock / session resign: cancel active tools/tasks while keeping loopback listener and sessions.
    func handleSessionBecameInactive() async {
        await toolExecutor.cancelAllActive()
        await sessionRegistry.cancelAllTasks()
    }

    /// Nonisolated synchronous socket teardown for applicationWillTerminate (no semaphore/blocking waits).
    nonisolated func shutdownSync() {
        let handles = takeTeardownHandles()
        handles.server?.cancelAllConnectionsSync()
        handles.listener?.stop()
        Task { await self.stop() }
    }

    private nonisolated func takeTeardownHandles() -> MCPTeardownHandles {
        teardownBox.withLock { current -> MCPTeardownHandles in
            let value = current
            current = MCPTeardownHandles()
            return value
        }
    }

    private var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    private func loadOrCreateTokenForStart() throws -> String {
        if let existing = try tokenStore.load(), !existing.isEmpty {
            return existing
        }
        let generated = try tokenGenerator()
        try tokenStore.save(token: generated)
        return generated
    }

    private func activeHandles(listener: any MCPSocketListener, server: MCPSocketServer, listenerToken: UUID) {
        currentListenerToken = listenerToken
        listenerActive = true
        teardownBox.withLock { $0 = MCPTeardownHandles(listener: listener, server: server) }
    }

    private func clearActiveHandles() {
        currentListenerToken = nil
        listenerActive = false
        teardownBox.withLock { $0 = MCPTeardownHandles() }
        boundPortBox.withLock { $0 = 0 }
    }

    private static func mapTokenStartupError(_ error: Error) -> MCPStartupError {
        mapTokenStoreError(error) ?? .tokenGenerationFailed
    }

    private static func mapTokenStoreError(_ error: Error) -> MCPStartupError? {
        guard let tokenError = error as? MCPTokenStoreError else { return nil }
        switch tokenError {
        case let .keychain(status): return .keychainUnavailable(status)
        case .invalidData: return .keychainUnavailable(errSecDecode)
        case .randomGenerationFailed: return .tokenGenerationFailed
        }
    }

    private func teardownAndWait() async {
        currentListenerToken = nil
        listenerActive = false
        boundPortBox.withLock { $0 = 0 }
        let handles = takeTeardownHandles()
        handles.server?.cancelAllConnectionsSync()
        handles.listener?.stop()
        await handles.listener?.waitUntilStopped()
    }

    func handleListenerEvent(_ event: MCPSocketListenerEvent, listenerToken: UUID?) async {
        guard let listenerToken, listenerToken == currentListenerToken else { return }
        switch event {
        case let .ready(port):
            guard state == .starting else { return }
            boundPortBox.withLock { $0 = port }
        case let .failed(error):
            guard isRunning || state == .starting else { return }
            generation += 1
            stepToken += 1
            let failureStepToken = stepToken
            await teardownAndWait()
            guard stepToken == failureStepToken else { return }
            await sessionRegistry.removeAllSessions()
            await toolExecutor.cancelAllActive()
            guard stepToken == failureStepToken else { return }
            setState(.failed(error == .portInUse ? .portInUse : .bindFailed))
        case .cancelled:
            return
        }
    }

    private func setState(_ next: MCPServerState) {
        state = next
        onStateChange?(next)
    }

    private static func mapStartupError(_ error: Error) -> MCPStartupError {
        if let bind = error as? MCPSocketBindError {
            return bind == .portInUse ? .portInUse : .bindFailed
        }
        return mapTokenStoreError(error) ?? .bindFailed
    }
}

extension MCPServerController {
    /// Generates and persists the new token in Keychain BEFORE swapping in-memory token or clearing sessions.
    /// On Keychain failure returns false with previous token and sessions untouched.
    @discardableResult
    func rotateToken() async -> Bool {
        do {
            let newToken = try tokenGenerator()
            try tokenStore.save(token: newToken)
            tokenBox.update(newToken)
            hasLoadedTokenInMemory = true
            await sessionRegistry.removeAllSessions()
            await toolExecutor.cancelAllActive()
            return true
        } catch {
            return false
        }
    }

    /// Generates the JSON client config on explicit user action only. Never writes pasteboard itself.
    func makeClientConfigSnippet() async throws -> String {
        if !hasLoadedTokenInMemory {
            let token = try loadOrCreateTokenForStart()
            tokenBox.update(token)
            hasLoadedTokenInMemory = true
        }
        let port = if case let .running(runningPort) = state {
            Int(runningPort)
        } else {
            configuredPort
        }
        let token = tokenBox.current()
        let root: [String: Any] = [
            "mcpServers": [
                "pinsnap": [
                    "type": "http",
                    "url": "http://127.0.0.1:\(port)/mcp",
                    "headers": ["Authorization": "Bearer \(token)"]
                ]
            ]
        ]
        let data = try JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
