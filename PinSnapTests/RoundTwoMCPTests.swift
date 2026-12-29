import Foundation
@testable import PinSnap
import Testing

struct RoundTwoMCPLifecycleTests {
    private func makeController(
        factory: FakeListenerFactory,
        registry: MCPSessionRegistry = MCPSessionRegistry(),
        port: Int = 43789
    ) -> MCPServerController {
        MCPServerController(
            tokenStore: FakeTokenStore(initialToken: testMCPToken),
            configuredPort: port,
            sessionRegistry: registry,
            toolExecutor: FakeMCPToolExecutor(),
            makeListener: { factory.make(port: $0) }
        )
    }

    @Test("CR2-09 current listener .failed stops listener, cancels open connections, and allows clean stop")
    func currentListenerFailureTearsDownHandles() async throws {
        let factory = FakeListenerFactory()
        let registry = MCPSessionRegistry()
        let controller = makeController(factory: factory, registry: registry)
        await controller.start()
        let listener = try #require(factory.created.first)
        let connection = FakeMCPSocketConnection()
        listener.emitConnection(connection)
        #expect(connection.feed(Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:43789\r\n".utf8)))
        _ = await registry.createSession(negotiatedVersion: "2025-06-18")

        listener.emitFailed(.bindFailed)
        #expect(await eventuallyAsync {
            let state = await controller.currentState()
            if case .failed = state { return connection.cancelCount >= 1 }
            return false
        })
        #expect(listener.stopCount >= 1)
        #expect(connection.cancelCount >= 1)
        #expect(await registry.sessionCount() == 0)
        #expect(await controller.currentState() == .failed(.bindFailed))

        await controller.stop()
        #expect(await controller.currentState() == .stopped)
        await controller.stop()
        #expect(await controller.currentState() == .stopped)
    }

    @Test("CR2-10 stale old-listener failed and ready events cannot tear down or repoint new listener")
    func staleListenerEventsIgnoredAfterRebind() async throws {
        let factory = FakeListenerFactory()
        let registry = MCPSessionRegistry()
        let controller = makeController(factory: factory, registry: registry, port: 5000)
        await controller.start()
        let oldListener = try #require(factory.created.first)
        #expect(oldListener.port == 5000)
        await controller.applyPort(5001)
        #expect(await controller.currentState() == .running(port: 5001))
        let newListener = try #require(factory.created.last)
        #expect(newListener.port == 5001)
        let initRequest = mcpHTTPRequestData(host: "127.0.0.1:5001", token: testMCPToken, bodyObject: mcpInitBody())
        let initialResponse = try #require(await sendOverListener(newListener, initRequest))
        #expect(initialResponse.status == 200)
        let sessionCount = await registry.sessionCount()
        #expect(sessionCount >= 1)

        oldListener.emitFailed(.bindFailed)
        oldListener.emitEvent(.ready(boundPort: 5000))
        for _ in 0 ..< 50 { await Task.yield() }

        #expect(await controller.currentState() == .running(port: 5001))
        #expect(await registry.sessionCount() == sessionCount)
        #expect(oldListener.stopCount >= 1)
        let goodRequest = mcpHTTPRequestData(host: "127.0.0.1:5001", token: testMCPToken, bodyObject: mcpInitBody())
        let goodHost = try #require(await sendOverListener(newListener, goodRequest))
        #expect(goodHost.status == 200)
        let badHostRequest = mcpHTTPRequestData(host: "127.0.0.1:5000", token: testMCPToken, bodyObject: mcpInitBody())
        let staleHost = try #require(await sendOverListener(newListener, badHostRequest))
        #expect(staleHost.status == 400)

        newListener.emitFailed(.bindFailed)
        #expect(await eventuallyAsync {
            await controller.currentState() == .failed(.bindFailed)
        })
        #expect(newListener.stopCount >= 1)
        await controller.stop()
    }
}

@MainActor
struct RoundTwoMCPStatusAndCopyTests {
    @Test("CR2-11 overlapping status refreshes apply only newest snapshot and map retry visibility flags")
    func statusRefreshSequenceGuardDropsStaleFetch() async {
        let appDelegate = AppDelegate()
        let starting = MCPControllerStatusSnapshot(state: .starting, configuredPort: 5001)
        let running = MCPControllerStatusSnapshot(state: .running(port: 5001), configuredPort: 5001)
        let firstEntered = R1Signal()
        let releaseFirst = R1Signal()
        let applied = R1LockBox<[MCPControllerStatusSnapshot]>([])

        let staleTask = appDelegate.runMCPStatusRefresh(
            fetch: {
                await firstEntered.signal()
                await releaseFirst.wait()
                return starting
            },
            apply: { snapshot in applied.update { $0.append(snapshot) } }
        )
        await firstEntered.wait()
        let newestTask = appDelegate.runMCPStatusRefresh(
            fetch: { running },
            apply: { snapshot in applied.update { $0.append(snapshot) } }
        )
        await newestTask.value
        await releaseFirst.signal()
        await staleTask.value

        #expect(applied.get() == [running])
        let (runningText, runningIsError) = AppDelegate.mcpStatusText(
            state: running.state,
            configuredPort: running.configuredPort
        )
        #expect(runningText == L10n.format("settings.mcp.statusListening", "5001"))
        #expect(!runningIsError, "Retry button is hidden when isError is false")
        let failed = MCPServerState.failed(.bindFailed)
        let (failedText, failedIsError) = AppDelegate.mcpStatusText(state: failed, configuredPort: 5001)
        #expect(failedText == L10n.tr("settings.mcp.errorBindFailed"))
        #expect(failedIsError, "Retry button is visible when isError is true")
    }

    @Test("CR2-11 statusSnapshot returns state and configuredPort from one actor turn")
    func atomicStatusSnapshotMatchesState() async {
        let factory = FakeListenerFactory()
        let controller = MCPServerController(
            tokenStore: FakeTokenStore(initialToken: testMCPToken),
            configuredPort: 5123,
            toolExecutor: FakeMCPToolExecutor(),
            makeListener: { factory.make(port: $0) }
        )
        let stopped = await controller.statusSnapshot()
        #expect(stopped == MCPControllerStatusSnapshot(state: .stopped, configuredPort: 5123))
        await controller.start()
        let running = await controller.statusSnapshot()
        #expect(running.state == .running(port: 5123))
        #expect(running.configuredPort == 5123)
        await controller.stop()
    }

    @Test("CR2-12 copy-config confirmation distinguishes running, stopped, and copy failure in both locales")
    func configCopyConfirmationMessagesAndLocalization() {
        #expect(
            AppDelegate.mcpConfigCopyConfirmation(copySucceeded: true, serverRunning: true)
                == L10n.tr("settings.mcp.configCopied")
        )
        #expect(
            AppDelegate.mcpConfigCopyConfirmation(copySucceeded: true, serverRunning: false)
                == L10n.tr("settings.mcp.configCopiedServerOff")
        )
        #expect(
            AppDelegate.mcpConfigCopyConfirmation(copySucceeded: false, serverRunning: false)
                == L10n.tr("settings.mcp.configCopyFailed")
        )
        #expect(
            AppDelegate.mcpConfigCopyConfirmation(copySucceeded: false, serverRunning: true)
                == L10n.tr("settings.mcp.configCopyFailed")
        )

        let key = "settings.mcp.configCopiedServerOff"
        let en = L10n.tr(key, language: .en)
        let zh = L10n.tr(key, language: .zhHans)
        #expect(en != key && !en.isEmpty)
        #expect(zh != key && !zh.isEmpty)
        #expect(!en.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF })
        #expect(zh != en)
    }
}
