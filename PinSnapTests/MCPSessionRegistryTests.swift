import Foundation
import os
@testable import PinSnap
import Testing

private final class FakeClock: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: 0.0)
    var now: TimeInterval { storage.withLock { $0 } }
    func advance(by seconds: TimeInterval) { storage.withLock { $0 += seconds } }
}

private func makeInitializedProcessor(
    registry: MCPSessionRegistry = MCPSessionRegistry(),
    tool: MCPToolExecuting = FakeMCPToolExecutor()
) async -> (MCPRequestProcessor, String) {
    let box = MCPTokenBox()
    box.update(testMCPToken)
    let processor = MCPRequestProcessor(tokenBox: box, sessionRegistry: registry, toolExecutor: tool)
    let response = await sendThroughParser(mcpHTTPRequestData(bodyObject: mcpInitBody()), processor: processor)
    let sid = headerValue("Mcp-Session-Id", in: response?.headers ?? []) ?? ""
    return (processor, sid)
}

struct MCPSessionCapacityAndTTLTests {
    @Test("Session capacity max 64 returns 503 on 65th without evicting stored sessions")
    func maxSessionsNoEviction() async throws {
        let registry = MCPSessionRegistry()
        let (processor, firstID) = await makeInitializedProcessor(registry: registry)
        #expect(firstID.isEmpty == false)

        var ids = [firstID]
        for _ in 1 ..< 64 {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(bodyObject: mcpInitBody()),
                processor: processor
            ))
            #expect(result.status == 200)
            if let sid = headerValue("Mcp-Session-Id", in: result.headers) { ids.append(sid) }
        }
        #expect(ids.count == 64)
        let mcpCheck1 = await registry.sessionCount() == 64
        #expect(mcpCheck1)

        let sixtyFifth = try #require(await sendThroughParser(
            mcpHTTPRequestData(bodyObject: mcpInitBody()),
            processor: processor
        ))
        #expect(sixtyFifth.status == 503)
        #expect(jsonRPCObject(from: sixtyFifth.body)?["code"] as? String == "too_many_sessions")
        let mcpCheck2 = await registry.sessionCount() == 64
        #expect(mcpCheck2)

        for sid in ids {
            let ping = try #require(await sendThroughParser(
                mcpHTTPRequestData(sessionID: sid, bodyObject: ["jsonrpc": "2.0", "id": 1, "method": "ping"]),
                processor: processor
            ))
            #expect(ping.status == 200, "Stored session \(sid) must remain usable after 503")
        }
    }

    @Test("Idle TTL policy .thirtyMinutes expires lazily with injected clock and .noIdleExpiry survives 10 hours")
    func ttlPoliciesWithInjectedClock() async throws {
        let clock = FakeClock()
        let expiring = MCPSessionRegistry(
            policy: .thirtyMinutes,
            clock: { clock.now }
        )
        guard let info = await expiring.createSession(negotiatedVersion: "2025-06-18") else {
            Issue.record("Expected session creation")
            return
        }
        clock.advance(by: 1700)
        #expect(await expiring.validateSession(info.id) != nil) // touch at 1700s
        clock.advance(by: 200)
        #expect(await expiring.validateSession(info.id) != nil) // 1900s from start, 200s from touch
        clock.advance(by: 1800 + 1e-6) // past 30m idle from last touch
        let mcpCheck3 = await expiring.validateSession(info.id) == nil
        #expect(mcpCheck3)
        let mcpCheck4 = await expiring.sessionCount() == 0
        #expect(mcpCheck4)

        let (processor, _) = await makeInitializedProcessor(registry: expiring)
        let expiredHTTP = try #require(await sendThroughParser(
            mcpHTTPRequestData(sessionID: info.id, bodyObject: ["jsonrpc": "2.0", "id": 1, "method": "ping"]),
            processor: processor
        ))
        #expect(expiredHTTP.status == 404)

        let noExpiryClock = FakeClock()
        let noExpiry = MCPSessionRegistry(clock: { noExpiryClock.now }) // production default policy
        guard let kept = await noExpiry.createSession(negotiatedVersion: "2025-06-18") else {
            Issue.record("Expected default policy session")
            return
        }
        noExpiryClock.advance(by: 10 * 3600)
        let mcpCheck5 = await noExpiry.validateSession(kept.id) != nil
        #expect(mcpCheck5)
        let processorBox = MCPTokenBox()
        processorBox.update(testMCPToken)
        let keepProcessor = MCPRequestProcessor(
            tokenBox: processorBox,
            sessionRegistry: noExpiry,
            toolExecutor: FakeMCPToolExecutor()
        )
        let keepPing = try #require(await sendThroughParser(
            mcpHTTPRequestData(sessionID: kept.id, bodyObject: ["jsonrpc": "2.0", "id": 2, "method": "ping"]),
            processor: keepProcessor
        ))
        #expect(keepPing.status == 200)
    }
}

private struct ImmediateValue: Sendable { let value: Int }

final class ProbeGate: Sendable {
    private struct State {
        var started = false
        var cancelled = false
        var finished = false
        var continuation: CheckedContinuation<Void, Never>?
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())

    var cancelled: Bool { storage.withLock { $0.cancelled } }
    var started: Bool { storage.withLock { $0.started } }

    func run() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let resumeNow = storage.withLock { state -> Bool in
                    state.started = true
                    if Task.isCancelled || state.cancelled {
                        state.cancelled = true
                        state.finished = true
                        return true
                    }
                    state.continuation = cont
                    return false
                }
                if resumeNow { cont.resume() }
            }
        } onCancel: {
            let cont = storage.withLock { state -> CheckedContinuation<Void, Never>? in
                state.cancelled = true
                let value = state.continuation
                state.continuation = nil
                return value
            }
            cont?.resume()
        }
    }

    func finish() {
        let cont = storage.withLock { state -> CheckedContinuation<Void, Never>? in
            state.finished = true
            let value = state.continuation
            state.continuation = nil
            return value
        }
        cont?.resume()
    }
}

struct MCPTaskRegistrationTests {
    @Test("1,000 immediate non-suspending tasks complete with active count 0 and immediate ID reuse without 409")
    func thousandImmediateTasksReuseSameKey() async {
        let registry = MCPSessionRegistry()
        let key = SessionRequestKey(sessionID: "s1", requestID: .int(42))
        for index in 0 ..< 1000 {
            let start = await registry.startRegistered(key: key) { ImmediateValue(value: index) }
            guard case let .started(task) = start else {
                Issue.record("Unexpected duplicate at iteration \(index)")
                return
            }
            let value = await task.value
            #expect(value.value == index)
            let mcpCheck6 = await registry.activeTaskCount() == 0
            #expect(mcpCheck6)
        }

        var handles: [Task<Int, Never>] = []
        for index in 0 ..< 1000 {
            let taskKey = SessionRequestKey(sessionID: "s1", requestID: .int(Int64(index)))
            let start = await registry.startRegistered(key: taskKey) { index }
            if case let .started(task) = start { handles.append(task) }
        }
        for task in handles { _ = await task.value }
        let mcpCheck7 = await registry.activeTaskCount() == 0
        #expect(mcpCheck7)
    }

    @Test("Stale runToken completion after removal cannot remove newer task reusing same key")
    func staleRunTokenProtection() async {
        let registry = MCPSessionRegistry()
        let key = SessionRequestKey(sessionID: "s1", requestID: .int(7))
        let gateA = GateBox()
        let gateB = GateBox()

        let startA = await registry.startRegistered(key: key) {
            await gateA.wait()
            return "A"
        }
        guard case let .started(taskA) = startA else { Issue.record("Expected A"); return }
        let mcpCheck8 = await eventuallyAsync { await registry.activeTaskCount() == 1 }
        #expect(mcpCheck8)
        guard let tokenA = await registry.currentRunToken(for: key) else { Issue.record("tokenA"); return }

        await registry.removeTask(key: key) // cancels handle and removes entry while A still suspended
        let startB = await registry.startRegistered(key: key) {
            await gateB.wait()
            return "B"
        }
        guard case let .started(taskB) = startB else { Issue.record("Expected B"); return }
        guard let tokenB = await registry.currentRunToken(for: key) else { Issue.record("tokenB"); return }
        #expect(tokenB != tokenA)

        gateA.release()
        let mcpCheck9 = await taskA.value == "A"
        #expect(mcpCheck9)
        let mcpCheck10 = await registry.hasTask(for: key)
        #expect(mcpCheck10)
        let mcpCheck11 = await registry.currentRunToken(for: key) == tokenB
        #expect(mcpCheck11)
        #expect(!taskB.isCancelled)

        // Direct late duplicate stale cleanup also ignored
        await registry.complete(key: key, runToken: tokenA)
        let mcpCheck12 = await registry.hasTask(for: key)
        #expect(mcpCheck12)
        gateB.release()
        let mcpCheck13 = await taskB.value == "B"
        #expect(mcpCheck13)
        let mcpCheck14 = await registry.activeTaskCount() == 0
        #expect(mcpCheck14)
    }

    @Test("Duplicate in-flight requestID returns HTTP 409 while first task continues")
    func duplicateInFlightAndDistinctIDs() async throws {
        let probe = ProbeGate()
        let tool = FakeMCPToolExecutor { _, _ in
            await probe.run()
            return MCPToolResultFormatting.callToolResultData(
                content: [["type": "text", "text": "done"]],
                isError: false
            )
        }
        let registry = MCPSessionRegistry()
        let (processor, sid) = await makeInitializedProcessor(registry: registry, tool: tool)

        let firstTask = Task {
            await sendThroughParser(
                mcpHTTPRequestData(sessionID: sid, bodyObject: [
                    "jsonrpc": "2.0", "id": 55, "method": "tools/call",
                    "params": ["name": "list_displays", "arguments": [:]]
                ]),
                processor: processor
            )
        }
        let mcpCheck15 = await eventually { probe.started }
        #expect(mcpCheck15)
        #expect(tool.callCount == 1)

        let duplicate = try #require(await sendThroughParser(
            mcpHTTPRequestData(sessionID: sid, bodyObject: [
                "jsonrpc": "2.0", "id": 55, "method": "tools/call",
                "params": ["name": "list_displays", "arguments": [:]]
            ]),
            processor: processor
        ))
        #expect(duplicate.status == 409)
        let dupJSON = try #require(jsonRPCObject(from: duplicate.body))
        #expect(dupJSON["code"] as? String == "duplicate_request_id")
        #expect(dupJSON["error"] == nil && dupJSON["result"] == nil)
        #expect(!probe.cancelled)
        #expect(tool.callCount == 1)

        probe.finish()
        let firstResult = try #require(await firstTask.value)
        #expect(firstResult.status == 200)
        let mcpCheck16 = await registry.activeTaskCount() == 0
        #expect(mcpCheck16)
    }

    @Test("notifications/cancelled cancels only target task A leaving concurrent task B running")
    func cancelNotificationTargetsOnlyMatchingKey() async throws {
        let probeA = ProbeGate()
        let probeB = ProbeGate()
        defer {
            probeA.finish()
            probeB.finish()
        }
        let counter = OSAllocatedUnfairLock(initialState: 0)
        let routingTool = FakeMCPToolExecutor { _, _ in
            let index = counter.withLock { value -> Int in value += 1; return value }
            if index == 1 { await probeA.run() } else { await probeB.run() }
            return MCPToolResultFormatting.callToolResultData(content: [["type": "text", "text": "ok"]], isError: false)
        }
        let registry = MCPSessionRegistry()
        let (processor, sid) = await makeInitializedProcessor(registry: registry, tool: routingTool)

        let responseATask = Task { await postCall(processor, session: sid, id: 101) }
        #expect(await eventually { probeA.started })
        let responseBTask = Task { await postCall(processor, session: sid, id: 102) }
        #expect(await eventually { probeB.started })
        let mcpCheck18 = await registry.activeTaskCount() == 2
        #expect(mcpCheck18)

        let cancelResponse = try #require(await sendThroughParser(
            mcpHTTPRequestData(sessionID: sid, bodyObject: [
                "jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 101]
            ]),
            processor: processor
        ))
        #expect(cancelResponse.status == 202)
        #expect(cancelResponse.body.isEmpty)
        _ = await responseATask.value
        #expect(probeA.cancelled == true)
        #expect(probeB.cancelled == false)
        let mcpCheck19 = await registry.hasTask(for: SessionRequestKey(sessionID: sid, requestID: .int(102)))
        #expect(mcpCheck19)

        probeB.finish()
        let resB = try #require(await responseBTask.value)
        #expect(resB.status == 200)
        let mcpCheck20 = await registry.activeTaskCount() == 0
        #expect(mcpCheck20)
    }
}

private func postCall(
    _ processor: MCPRequestProcessor,
    session: String,
    id: Any
) async -> MCPTestResponse? {
    await sendThroughParser(
        mcpHTTPRequestData(sessionID: session, bodyObject: [
            "jsonrpc": "2.0", "id": id, "method": "tools/call",
            "params": ["name": "list_displays", "arguments": [:]]
        ]),
        processor: processor
    )
}

extension MCPTaskRegistrationTests {
    @Test("Concurrent string id '7' and integer id 7 are distinct in-flight keys and both succeed without 409")
    func stringVersusIntInFlightKeys() async throws {
        let gate = GateBox()
        let tool = FakeMCPToolExecutor { _, _ in
            await gate.wait()
            return MCPToolResultFormatting.callToolResultData(content: [["type": "text", "text": "ok"]], isError: false)
        }
        let registry = MCPSessionRegistry()
        let (processor, sid) = await makeInitializedProcessor(registry: registry, tool: tool)
        async let stringTask = postCall(processor, session: sid, id: "7")
        async let intTask = postCall(processor, session: sid, id: 7)
        let mcpCheck21 = await eventually { tool.callCount == 2 }
        #expect(mcpCheck21)
        let mcpCheck22 = await registry.activeTaskCount() == 2
        #expect(mcpCheck22)
        gate.release()
        let stringResult = try #require(await stringTask)
        let intResult = try #require(await intTask)
        #expect(stringResult.status == 200 && intResult.status == 200)
        #expect(jsonRPCObject(from: stringResult.body)?["id"] as? String == "7")
        #expect((jsonRPCObject(from: intResult.body)?["id"] as? NSNumber)?.int64Value == 7)
        let mcpCheck23 = await registry.activeTaskCount() == 0
        #expect(mcpCheck23)
    }
}
