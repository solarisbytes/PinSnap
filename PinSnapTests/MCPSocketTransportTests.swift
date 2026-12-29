import Foundation
import os
@testable import PinSnap
import Testing

struct MCPSocketTransportTests {
    private struct SocketServerContext {
        let server: MCPSocketServer
        let registry: MCPSessionRegistry
        let tool: FakeMCPToolExecutor
        let scheduler: ManualTimeoutScheduler
    }

    private func makeSocketServer(
        tokenBox: MCPTokenBox = MCPTokenBox(),
        tool: FakeMCPToolExecutor = FakeMCPToolExecutor(),
        scheduler: ManualTimeoutScheduler = ManualTimeoutScheduler()
    ) -> SocketServerContext {
        tokenBox.update(testMCPToken)
        let registry = MCPSessionRegistry()
        let processor = MCPRequestProcessor(
            tokenBox: tokenBox,
            sessionRegistry: registry,
            toolExecutor: tool
        )
        let server = MCPSocketServer(
            processor: processor,
            readTimeoutScheduler: scheduler,
            boundPortProvider: { 43789 }
        )
        return SocketServerContext(server: server, registry: registry, tool: tool, scheduler: scheduler)
    }

    @Test("Stage 1 socket cap admits 32 connections and closes 33rd immediately with zero response bytes")
    func connectionCapThirtyTwo() {
        let server = makeSocketServer().server
        var firstThirtyTwo: [FakeMCPSocketConnection] = []
        for _ in 0 ..< 32 {
            let connection = FakeMCPSocketConnection()
            server.admit(connection)
            firstThirtyTwo.append(connection)
        }
        #expect(server.openConnectionCount() == 32)
        #expect(firstThirtyTwo.allSatisfy { $0.cancelCount == 0 && $0.sendCount == 0 })

        let thirtyThird = FakeMCPSocketConnection()
        server.admit(thirtyThird)
        #expect(thirtyThird.cancelCount == 1)
        #expect(thirtyThird.sendCount == 0)
        #expect(thirtyThird.sentData.isEmpty)
        // Parser never invoked: feeding bytes after immediate close has no effect.
        _ = thirtyThird.feed(mcpHTTPRequestData())
        #expect(thirtyThird.sendCount == 0)
        #expect(server.openConnectionCount() == 32)

        // Closing one open connection releases its slot so a new connection can be admitted.
        firstThirtyTwo[0].simulateClose()
        #expect(server.openConnectionCount() == 31)
        let replacement = FakeMCPSocketConnection()
        server.admit(replacement)
        #expect(replacement.cancelCount == 0)
        #expect(server.openConnectionCount() == 32)
        server.cancelAllConnectionsSync()
        #expect(server.openConnectionCount() == 0)
    }

    @Test("Framing failures over socket send exact HTTP error JSON and never invoke tool executor")
    func socketFramingFailurePath() {
        let context = makeSocketServer()
        let server = context.server
        let tool = context.tool
        let connection = FakeMCPSocketConnection()
        server.admit(connection)
        let smuggling = mcpHTTPRequestData(extraHeaders: [("Transfer-Encoding", "chunked")])
        #expect(connection.feed(smuggling) == false)
        #expect(connection.sendCount == 1)
        #expect(connection.sentData.starts(with: Data("HTTP/1.1 400 ".utf8)))
        #expect(tool.callCount == 0)
    }

    @Test("10s read timeout closes incomplete connections without dispatch and is cancelled on body completion")
    func readTimeoutBehaviour() async {
        let scheduler = ManualTimeoutScheduler()
        let context = makeSocketServer(scheduler: scheduler)
        let server = context.server
        let registry = context.registry
        let tool = context.tool

        // 1) Incomplete headers time out at 10s and cannot later dispatch.
        let slow = FakeMCPSocketConnection()
        server.admit(slow)
        #expect(scheduler.activeDelays() == [10])
        let partial = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n".utf8)
        #expect(slow.feed(partial) == true)
        scheduler.fireMatching(delay: 10)
        #expect(slow.cancelCount == 1)
        #expect(server.openConnectionCount() == 0)
        #expect(slow.feed(Data("\r\n\r\n".utf8)) == false)
        #expect(tool.callCount == 0)

        // 2) Session + slow tool: full body parse cancels 10s timer immediately and timer firing cannot abort tool.
        let session = await registry.createSession(negotiatedVersion: "2025-06-18")
        let sid = session?.id ?? "unused"
        let gate = GateBox()
        tool.setHandler { _, _ in
            await gate.wait()
            return MCPToolResultFormatting.callToolResultData(
                content: [["type": "text", "text": "slow-done"]],
                isError: false
            )
        }
        let runningConn = FakeMCPSocketConnection()
        server.admit(runningConn)
        let requestBytes = mcpHTTPRequestData(
            sessionID: sid,
            bodyObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "list_displays"]]
        )
        #expect(runningConn.feed(requestBytes) == false)
        #expect(scheduler.activeDelays().isEmpty) // 10s read timer cancelled at body parse
        scheduler.fireMatching(delay: 10)
        #expect(runningConn.cancelCount == 0)
        #expect(runningConn.sendCount == 0)
        let mcpCheck1 = await eventually { tool.callCount == 1 }
        #expect(mcpCheck1)

        gate.release()
        let mcpCheck2 = await eventually { runningConn.sendCount == 1 }
        #expect(mcpCheck2)
        #expect(runningConn.sentData.starts(with: Data("HTTP/1.1 200 OK".utf8)))
    }
}

/// Simple async one-shot gate for suspending fake work deterministically.
final class GateBox: Sendable {
    private struct State {
        var isOpen = false
        var continuations: [CheckedContinuation<Void, Never>] = []
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())

    func wait() async {
        await withCheckedContinuation { continuation in
            let shouldResume = storage.withLock { state -> Bool in
                if state.isOpen { return true }
                state.continuations.append(continuation)
                return false
            }
            if shouldResume { continuation.resume() }
        }
    }

    func release() {
        let pending = storage.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isOpen = true
            let values = state.continuations
            state.continuations.removeAll()
            return values
        }
        for continuation in pending { continuation.resume() }
    }
}
