import Foundation
import os
@testable import PinSnap
import Security
import Testing

final class FakeListenerFactory: Sendable {
    private struct State {
        var failures: [MCPSocketBindError] = []
        var created: [FakeMCPSocketListener] = []
        var callCount = 0
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())
    let log = FakeListenerLog()

    func enqueueFailure(_ failure: MCPSocketBindError) {
        storage.withLock { $0.failures.append(failure) }
    }

    var created: [FakeMCPSocketListener] { storage.withLock { $0.created } }
    var callCount: Int { storage.withLock { $0.callCount } }

    func make(port: Int) -> any MCPSocketListener {
        storage.withLock { state -> FakeMCPSocketListener in
            state.callCount += 1
            let item = FakeMCPSocketListener(port: port, log: log)
            if !state.failures.isEmpty {
                let failure = state.failures.removeFirst()
                item.setStartFailure(failure)
            }
            state.created.append(item)
            return item
        }
    }
}

private func makeController(
    tokenStore: FakeTokenStore = FakeTokenStore(),
    factory: FakeListenerFactory = FakeListenerFactory(),
    sessionRegistry: MCPSessionRegistry = MCPSessionRegistry(),
    tool: FakeMCPToolExecutor = FakeMCPToolExecutor(),
    tokenGenerator: @escaping @Sendable () throws -> String = { try MCPAuth.generateToken() },
    initialPort: Int = 43789
) -> MCPServerController {
    MCPServerController(
        tokenStore: tokenStore,
        configuredPort: initialPort,
        sessionRegistry: sessionRegistry,
        toolExecutor: tool,
        makeListener: { port in factory.make(port: port) },
        tokenGenerator: tokenGenerator
    )
}

struct MCPServerControllerLifecycleTests {
    @Test(
        "Startup loads/generates Keychain token once, zero loads during 50 authenticated requests, no plaintext prefs"
    )
    func startupTokenOnceAndZeroLoadsPerRequest() async throws {
        let tokenStore = FakeTokenStore(initialToken: nil)
        let factory = FakeListenerFactory()
        let defaultsSuite = "PinSnapTests.MCPTokenPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsSuite))
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }

        let controller = makeController(tokenStore: tokenStore, factory: factory)
        await controller.start()
        let mcpCheck1 = await controller.currentState() == .running(port: 43789)
        #expect(mcpCheck1)
        #expect(tokenStore.loadCallCount == 1)
        #expect(tokenStore.saveCallCount == 1)
        let storedToken = try #require(tokenStore.savedToken)
        #expect(storedToken.count == 43)

        // Feed 50 authenticated requests over fake socket connections into controller's real socket server
        guard let listener = factory.created.first else { Issue.record("No listener"); return }
        var lastSession = ""
        let initResponse = await sendOverListener(
            listener,
            mcpHTTPRequestData(token: storedToken, bodyObject: mcpInitBody())
        )
        #expect(initResponse?.status == 200)
        lastSession = headerValue("Mcp-Session-Id", in: initResponse?.headers ?? []) ?? ""
        #expect(!lastSession.isEmpty)

        for index in 0 ..< 50 {
            let response = await sendOverListener(
                listener,
                mcpHTTPRequestData(
                    token: storedToken,
                    sessionID: lastSession,
                    bodyObject: ["jsonrpc": "2.0", "id": index + 1, "method": "ping"]
                )
            )
            #expect(response?.status == 200)
        }
        #expect(tokenStore.loadCallCount == 1)

        // Wrong token on all stages gets 401 and does not read Keychain or session table
        let wrongAuth = await sendOverListener(
            listener,
            mcpHTTPRequestData(token: "wrong-token", bodyObject: mcpInitBody())
        )
        #expect(wrongAuth?.status == 401)
        #expect(tokenStore.loadCallCount == 1)

        // UserDefaults never stores token
        let prefsStore = MCPPreferencesStore(defaults: defaults)
        prefsStore.save(MCPPreferences(enabled: true, port: 43789))
        let values = defaults.dictionaryRepresentation().values.map { String(describing: $0) }
        #expect(!values.contains { $0.contains(storedToken) })
        await controller.stop()
    }

    @Test("Keychain load/save failure fails startup closed with typed OSStatus error and never binds listener")
    func keychainFailureFailsClosed() async {
        let loadStore = FakeTokenStore(initialToken: testMCPToken)
        loadStore.setLoadError(errSecInteractionNotAllowed)
        let factory1 = FakeListenerFactory()
        let c1 = makeController(tokenStore: loadStore, factory: factory1)
        await c1.start()
        let mcpCheck2 = await c1.currentState() == .failed(.keychainUnavailable(errSecInteractionNotAllowed))
        #expect(mcpCheck2)
        #expect(factory1.callCount == 0)

        let saveStore = FakeTokenStore(initialToken: nil)
        saveStore.setSaveError(errSecNotAvailable)
        let factory2 = FakeListenerFactory()
        let c2 = makeController(tokenStore: saveStore, factory: factory2)
        await c2.start()
        let mcpCheck3 = await c2.currentState() == .failed(.keychainUnavailable(errSecNotAvailable))
        #expect(mcpCheck3)
        #expect(factory2.callCount == 0)
    }

    @Test("Port change stops old listener before starting new one and closes old fake connections")
    func portChangeSerializedStopBeforeStart() async throws {
        let factory = FakeListenerFactory()
        let controller = makeController(factory: factory, initialPort: 43789)
        await controller.start()
        let oldListener = try #require(factory.created.first)
        let oldConnection = FakeMCPSocketConnection()
        oldListener.emitConnection(oldConnection)

        await controller.applyPort(43800)
        let mcpCheck4 = await controller.currentState() == .running(port: 43800)
        #expect(mcpCheck4)
        #expect(factory.log.entries.count == 3)
        let entries = factory.log.entries
        let stopIndex = try #require(entries.firstIndex(of: "stop(43789)"))
        let newStartIndex = try #require(entries.lastIndex(of: "start(43800)"))
        #expect(stopIndex < newStartIndex)
        #expect(oldListener.stopCount == 1)
        #expect(oldConnection.cancelCount >= 1)
        await controller.stop()
    }

    @Test("Bind failure transitions once to failed with no restart loop and manual retry binds cleanly")
    func bindFailureAndManualRetry() async {
        let factory = FakeListenerFactory()
        factory.enqueueFailure(.portInUse)
        let controller = makeController(factory: factory)
        await controller.start()
        let mcpCheck5 = await controller.currentState() == .failed(.portInUse)
        #expect(mcpCheck5)
        #expect(factory.callCount == 1)
        #expect(factory.created.first?.startCount == 1)
        for _ in 0 ..< 30 { await Task.yield() }
        #expect(factory.callCount == 1)
        #expect(factory.created.count == 1)

        await controller.start() // explicit user Retry
        let mcpCheck6 = await controller.currentState() == .running(port: 43789)
        #expect(mcpCheck6)
        #expect(factory.callCount == 2)
        #expect(factory.created[1].startCount == 1)
        await controller.stop()
    }

    private struct RotationContext {
        let tokenStore: FakeTokenStore
        let factory: FakeListenerFactory
        let controller: MCPServerController
        let listener: FakeMCPSocketListener
        let probe: ProbeGate
        let tool: FakeMCPToolExecutor
        let oldSession: String
    }

    private func makeRotationContext() async throws -> RotationContext {
        let tokenStore = FakeTokenStore(initialToken: "TEST_ONLY_ROTATE_OLD_TOKEN")
        let factory = FakeListenerFactory()
        let registry = MCPSessionRegistry()
        let probe = ProbeGate()
        let tool = FakeMCPToolExecutor { _, _ in
            await probe.run()
            return MCPToolResultFormatting.callToolResultData(
                content: [["type": "text", "text": "slow"]],
                isError: false
            )
        }
        let counter = OSAllocatedUnfairLock(initialState: 0)
        let controller = makeController(
            tokenStore: tokenStore,
            factory: factory,
            sessionRegistry: registry,
            tool: tool,
            tokenGenerator: {
                counter.withLock { value -> String in
                    value += 1
                    return "TEST_ONLY_GENERATED_NEW_TOKEN_\(value)"
                }
            }
        )
        await controller.start()
        let listener = try #require(factory.created.first)
        let initResult = try #require(await sendOverListener(
            listener,
            mcpHTTPRequestData(token: "TEST_ONLY_ROTATE_OLD_TOKEN", bodyObject: mcpInitBody())
        ))
        #expect(initResult.status == 200)
        let oldSession = try #require(headerValue("Mcp-Session-Id", in: initResult.headers))
        return RotationContext(
            tokenStore: tokenStore,
            factory: factory,
            controller: controller,
            listener: listener,
            probe: probe,
            tool: tool,
            oldSession: oldSession
        )
    }

    @Test("Token rotation cancels in-flight tasks and sessions without listener restart")
    func rotationCancelsInFlightWork() async throws {
        let ctx = try await makeRotationContext()
        let slowTask = Task {
            await sendOverListener(
                ctx.listener,
                mcpHTTPRequestData(
                    token: "TEST_ONLY_ROTATE_OLD_TOKEN",
                    sessionID: ctx.oldSession,
                    bodyObject: [
                        "jsonrpc": "2.0", "id": 9, "method": "tools/call",
                        "params": ["name": "list_displays", "arguments": [:]]
                    ]
                )
            )
        }
        #expect(await eventually { ctx.probe.started })
        #expect(await ctx.controller.rotateToken())
        #expect(await eventually { ctx.probe.cancelled })
        _ = await slowTask.value
        #expect(ctx.factory.created.count == 1 && ctx.listener.startCount == 1)
        #expect(ctx.tool.cancelAllCount >= 1)
        await ctx.controller.stop()
    }

    @Test("After rotation old token gets 401 and new token with old session gets 404 without listener restart")
    func rotationAuthCodes401And404() async throws {
        let ctx = try await makeRotationContext()
        #expect(await ctx.controller.rotateToken())

        let oldTokenOldSession = try #require(await sendOverListener(
            ctx.listener,
            mcpHTTPRequestData(
                token: "TEST_ONLY_ROTATE_OLD_TOKEN",
                sessionID: ctx.oldSession,
                bodyObject: ["jsonrpc": "2.0", "id": 1, "method": "ping"]
            )
        ))
        #expect(oldTokenOldSession.status == 401)

        let newToken = try #require(ctx.tokenStore.savedToken)
        #expect(newToken != "TEST_ONLY_ROTATE_OLD_TOKEN")
        let newTokenOldSession = try #require(await sendOverListener(
            ctx.listener,
            mcpHTTPRequestData(
                token: newToken,
                sessionID: ctx.oldSession,
                bodyObject: ["jsonrpc": "2.0", "id": 1, "method": "ping"]
            )
        ))
        #expect(newTokenOldSession.status == 404)
        #expect(ctx.listener.startCount == 1)
        await ctx.controller.stop()
    }

    @Test("Rotation Keychain save failure preserves old token, sessions and listener state")
    func rotationSaveFailureKeepsOldWorking() async throws {
        let tokenStore = FakeTokenStore(initialToken: "TEST_ONLY_STABLE_OLD_TOKEN")
        let factory = FakeListenerFactory()
        let registry = MCPSessionRegistry()
        let controller = makeController(tokenStore: tokenStore, factory: factory, sessionRegistry: registry)
        await controller.start()
        let listener = try #require(factory.created.first)
        let initResult = try #require(await sendOverListener(
            listener,
            mcpHTTPRequestData(token: "TEST_ONLY_STABLE_OLD_TOKEN", bodyObject: mcpInitBody())
        ))
        let session = try #require(headerValue("Mcp-Session-Id", in: initResult.headers))

        tokenStore.setSaveError(errSecIO)
        let mcpCheck9 = await controller.rotateToken() == false
        #expect(mcpCheck9)
        tokenStore.setSaveError(nil)

        let ping = try #require(await sendOverListener(
            listener,
            mcpHTTPRequestData(
                token: "TEST_ONLY_STABLE_OLD_TOKEN",
                sessionID: session,
                bodyObject: ["jsonrpc": "2.0", "id": 1, "method": "ping"]
            )
        ))
        #expect(ping.status == 200)
        let mcpCheck10 = await registry.containsSession(session)
        #expect(mcpCheck10)
        await controller.stop()
    }

    @Test("Disable closes fake connections and clears sessions; listener .failed after running maps once to failed")
    func disableAndListenerUnexpectedFailure() async throws {
        let tokenStore = FakeTokenStore(initialToken: testMCPToken)
        let factory = FakeListenerFactory()
        let registry = MCPSessionRegistry()
        let controller = makeController(tokenStore: tokenStore, factory: factory, sessionRegistry: registry)
        await controller.start()
        let listener = try #require(factory.created.first)
        let conn = FakeMCPSocketConnection()
        listener.emitConnection(conn)
        _ = await registry.createSession(negotiatedVersion: "2025-06-18")

        listener.emitFailed(.bindFailed)
        let mcpCheck11 = await eventuallyAsync {
            if case .failed = await controller.currentState() { return true }; return false
        }
        #expect(mcpCheck11)
        #expect(factory.created.count == 1) // no auto-restart spin
        let mcpCheck12 = await registry.sessionCount() == 0
        #expect(mcpCheck12)

        // Manual restart then disable
        await controller.start()
        let runningListener = factory.created.last
        let conn2 = FakeMCPSocketConnection()
        runningListener?.emitConnection(conn2)
        _ = await registry.createSession(negotiatedVersion: "2025-06-18")
        await controller.setEnabled(false)
        let mcpCheck13 = await controller.currentState() == .stopped
        #expect(mcpCheck13)
        #expect(conn2.cancelCount >= 1)
        let mcpCheck14 = await registry.sessionCount() == 0
        #expect(mcpCheck14)

        // shutdownSync closes sockets synchronously from nonisolated context
        await controller.setEnabled(true)
        let activeListener = try #require(factory.created.last)
        let conn3 = FakeMCPSocketConnection()
        activeListener.emitConnection(conn3)
        controller.shutdownSync()
        #expect(conn3.cancelCount >= 1)
        await controller.stop()
    }

    @Test("Copy config snippet uses bound URL and Bearer token and reuses cached token while running")
    func clientConfigSnippetFormat() async throws {
        let tokenStore = FakeTokenStore(initialToken: testMCPToken)
        let factory = FakeListenerFactory()
        let controller = makeController(tokenStore: tokenStore, factory: factory)
        await controller.start()
        let snippet = try await controller.makeClientConfigSnippet()
        let root = try #require(try JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: Any])
        let servers = try #require(root["mcpServers"] as? [String: Any])
        let pinsnap = try #require(servers["pinsnap"] as? [String: Any])
        #expect(pinsnap["type"] as? String == "http")
        #expect(pinsnap["url"] as? String == "http://127.0.0.1:43789/mcp")
        let headers = try #require(pinsnap["headers"] as? [String: Any])
        #expect(headers["Authorization"] as? String == "Bearer \(testMCPToken)")
        #expect(!snippet.contains(testMCPToken) == false) // snippet intentionally contains token for user copy

        // While running requests never touch Keychain; snippet generation reuses cached token (0 extra loads).
        let loadsBefore = tokenStore.loadCallCount
        _ = try await controller.makeClientConfigSnippet()
        #expect(tokenStore.loadCallCount == loadsBefore)
        await controller.stop()
    }
}
