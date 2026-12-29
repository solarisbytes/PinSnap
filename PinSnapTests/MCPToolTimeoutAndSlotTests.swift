import CoreGraphics
import Foundation
import os
@testable import PinSnap
import Testing

private final class NonCooperativeWorkerBox: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [CheckedContinuation<CGImage, Never>]())
    var pendingCount: Int { storage.withLock { $0.count } }

    func suspendUntilReleased() async -> CGImage {
        await withCheckedContinuation { continuation in
            storage.withLock { $0.append(continuation) }
        }
    }

    func releaseOne(image: CGImage) {
        let next = storage.withLock { pending -> CheckedContinuation<CGImage, Never>? in
            guard !pending.isEmpty else { return nil }
            return pending.removeFirst()
        }
        next?.resume(returning: image)
    }
}

private func makeCaptureInput(displayID: UInt32 = 1) -> MCPToolInput {
    .captureScreen(MCPCaptureScreenInput(
        displayID: displayID, rect: nil, format: .png, maxLongEdge: 2048, jpegQuality: 0.85
    ))
}

private func directToolResultCode(_ data: Data) -> String? {
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let content = obj["content"] as? [[String: Any]],
          let text = content.first?["text"] as? String,
          let textData = text.data(using: .utf8),
          let payload = try? JSONSerialization.jsonObject(with: textData) as? [String: Any]
    else { return nil }
    return payload["code"] as? String
}

@MainActor
struct MCPToolTimeoutAndSlotTests {
    @Test("Max-2 concurrency slot reentrancy returns immediate server_busy on 3rd without starting capture")
    func slotReentrancyBlocksThirdCall() async {
        let gate = GateBox()
        let capturer = FakeScreenCapturer()
        capturer.setHandler { _ in
            await gate.wait()
            return makeTestImage(width: 64, height: 64)
        }
        let harness = await MCPToolHarness(permissionGranted: true)
        let service = MCPToolService(
            screenCapturer: capturer,
            ocrRecognizer: harness.ocr,
            permissionProvider: harness.permission,
            snapshotProvider: harness.snapshotProvider,
            sessionStateProvider: harness.sessionState
        )
        let first = Task { await service.callTool(input: makeCaptureInput(), negotiatedVersion: "2025-06-18") }
        let second = Task { await service.callTool(input: makeCaptureInput(), negotiatedVersion: "2025-06-18") }
        let mcpCheck1 = await eventuallyAsync { await service.activeSlotCount() == 2 && capturer.callCount == 2 }
        #expect(mcpCheck1)

        let thirdData = await service.callTool(input: makeCaptureInput(), negotiatedVersion: "2025-06-18")
        #expect(directToolResultCode(thirdData) == "server_busy")
        for _ in 0 ..< 10 { await Task.yield() }
        #expect(capturer.callCount == 2)
        let mcpCheck2 = await service.activeSlotCount() == 2
        #expect(mcpCheck2)

        gate.release()
        let firstResult = await first.value
        let secondResult = await second.value
        #expect(directToolResultCode(firstResult) == nil)
        #expect(directToolResultCode(secondResult) == nil)
        let mcpCheck3 = await service.activeSlotCount() == 0
        #expect(mcpCheck3)
    }

    private struct TimeoutRig {
        let service: MCPToolService
        let registry: MCPSessionRegistry
        let sessionID: String
        let toolScheduler: ManualTimeoutScheduler
        let readScheduler: ManualTimeoutScheduler
        let nonCooperative: NonCooperativeWorkerBox
        let socketServer: MCPSocketServer
    }

    private func makeTimeoutRig() async throws -> TimeoutRig {
        let readScheduler = ManualTimeoutScheduler()
        let toolScheduler = ManualTimeoutScheduler()
        let nonCooperative = NonCooperativeWorkerBox()
        let capturer = FakeScreenCapturer()
        let callIndex = OSAllocatedUnfairLock(initialState: 0)
        capturer.setHandler { _ in
            let index = callIndex.withLock { value -> Int in value += 1; return value }
            if index == 1 { return await nonCooperative.suspendUntilReleased() }
            return makeTestImage(width: 320, height: 200)
        }
        let harness = await MCPToolHarness()
        let service = MCPToolService(
            screenCapturer: capturer,
            ocrRecognizer: harness.ocr,
            permissionProvider: harness.permission,
            snapshotProvider: harness.snapshotProvider,
            sessionStateProvider: harness.sessionState,
            timeoutScheduler: toolScheduler
        )
        let registry = MCPSessionRegistry()
        let session = try #require(await registry.createSession(negotiatedVersion: "2025-06-18"))
        let tokenBox = MCPTokenBox()
        tokenBox.update(testMCPToken)
        let processor = MCPRequestProcessor(tokenBox: tokenBox, sessionRegistry: registry, toolExecutor: service)
        let socketServer = MCPSocketServer(
            processor: processor,
            readTimeoutScheduler: readScheduler,
            boundPortProvider: { 43789 }
        )
        return TimeoutRig(
            service: service,
            registry: registry,
            sessionID: session.id,
            toolScheduler: toolScheduler,
            readScheduler: readScheduler,
            nonCooperative: nonCooperative,
            socketServer: socketServer
        )
    }

    private func startHungToolCall(on rig: TimeoutRig) -> (conn: FakeMCPSocketConnection, request: Data) {
        let conn = FakeMCPSocketConnection()
        rig.socketServer.admit(conn)
        let request = mcpHTTPRequestData(sessionID: rig.sessionID, bodyObject: [
            "jsonrpc": "2.0", "id": 77, "method": "tools/call",
            "params": ["name": "capture_screen", "arguments": ["displayID": 1]]
        ])
        _ = conn.feed(request)
        return (conn, request)
    }

    @Test("10s read timer cancelled at body parse and never cancels slow running tool")
    func readTimerCancelledAtBodyCompletion() async throws {
        let rig = try await makeTimeoutRig()
        defer { rig.socketServer.cancelAllConnectionsSync() }
        let conn = FakeMCPSocketConnection()
        rig.socketServer.admit(conn)
        let fullRequest = mcpHTTPRequestData(sessionID: rig.sessionID, bodyObject: [
            "jsonrpc": "2.0", "id": 76, "method": "tools/call",
            "params": ["name": "capture_screen", "arguments": ["displayID": 1]]
        ])
        #expect(rig.readScheduler.activeDelays() == [10])
        let headerEnd = try #require(fullRequest.range(of: Data("\r\n\r\n".utf8))?.upperBound)
        #expect(conn.feed(fullRequest.subdata(in: 0 ..< headerEnd)))
        rig.readScheduler.advance(by: 5)
        #expect(rig.readScheduler.activeDelays() == [10])
        #expect(conn.feed(fullRequest.subdata(in: headerEnd ..< fullRequest.count)) == false)
        #expect(rig.readScheduler.activeDelays().isEmpty)
        rig.readScheduler.fireMatching(delay: 10)
        #expect(conn.cancelCount == 0)
        let running = await eventuallyAsync { await rig.service.activeSlotCount() == 1 }
        #expect(running)
        rig.nonCooperative.releaseOne(image: makeTestImage(width: 320, height: 200))
        let completed = await eventually { conn.sendCount == 1 }
        #expect(completed)
        #expect(toolErrorCode(from: httpBodyOf(conn.sentData)) == nil)
    }

    @Test("60s tool timeout frees slot & registry immediately, discards late result and allows ID reuse")
    func toolTimeoutFreesSlotAndDiscardsLateResult() async throws {
        let rig = try await makeTimeoutRig()
        defer { rig.socketServer.cancelAllConnectionsSync() }
        let (conn, request) = startHungToolCall(on: rig)
        #expect(rig.readScheduler.activeDelays().isEmpty)
        let timerArmed = await eventuallyAsync {
            let slots = await rig.service.activeSlotCount()
            return slots == 1 && rig.toolScheduler.activeDelays() == [60]
        }
        #expect(timerArmed)
        rig.toolScheduler.advance(by: 60)
        let responded = await eventually { conn.sendCount == 1 }
        #expect(responded)
        #expect(await rig.service.activeSlotCount() == 0)
        #expect(rig.nonCooperative.pendingCount == 1)
        #expect(await rig.service.lingeringWorkerCount() == 1)
        #expect(await rig.registry.activeTaskCount() == 0)
        #expect(toolErrorCode(from: httpBodyOf(conn.sentData)) == "tool_timeout")

        rig.nonCooperative.releaseOne(image: makeTestImage(width: 320, height: 200))
        #expect(await eventuallyAsync { await rig.service.lingeringWorkerCount() == 0 })
        for _ in 0 ..< 20 { await Task.yield() }
        #expect(conn.sendCount == 1)
        #expect(await rig.service.activeSlotCount() == 0)

        let retryConn = FakeMCPSocketConnection()
        rig.socketServer.admit(retryConn)
        _ = retryConn.feed(request)
        #expect(await eventually { retryConn.sendCount == 1 })
        #expect(toolErrorCode(from: httpBodyOf(retryConn.sentData)) == nil)
        #expect(await rig.service.activeSlotCount() == 0)
    }

    @Test("4 lingering non-exited workers trigger server_busy cap until a worker exits")
    func lingeringWorkerCapOfFour() async throws {
        let nonCooperative = NonCooperativeWorkerBox()
        let capturer = FakeScreenCapturer()
        let count = OSAllocatedUnfairLock(initialState: 0)
        capturer.setHandler { _ in
            let index = count.withLock { value -> Int in value += 1; return value }
            if index <= 4 { return await nonCooperative.suspendUntilReleased() }
            return makeTestImage(width: 100, height: 80)
        }
        let harness = await MCPToolHarness()
        let service = MCPToolService(
            screenCapturer: capturer,
            ocrRecognizer: harness.ocr,
            permissionProvider: harness.permission,
            snapshotProvider: harness.snapshotProvider,
            sessionStateProvider: harness.sessionState,
            timeoutScheduler: harness.scheduler
        )
        try await fillLingeringWorkers(service: service, scheduler: harness.scheduler, capturer: capturer)
        #expect(await service.lingeringWorkerCount() == 4)
        #expect(await service.activeSlotCount() == 0)

        let rejected = await service.callTool(input: makeCaptureInput(), negotiatedVersion: "2025-06-18")
        #expect(directToolResultCode(rejected) == "server_busy")
        #expect(String(bytes: rejected, encoding: .utf8)?.contains("capture engine unresponsive; retry later") == true)
        #expect(capturer.callCount == 4)

        nonCooperative.releaseOne(image: makeTestImage(width: 100, height: 80))
        #expect(await eventuallyAsync { await service.lingeringWorkerCount() == 3 })
        let resumed = await service.callTool(input: makeCaptureInput(), negotiatedVersion: "2025-06-18")
        #expect(directToolResultCode(resumed) == nil)
        #expect(await service.activeSlotCount() == 0)
        #expect(await service.lingeringWorkerCount() == 3)
        for _ in 0 ..< 3 {
            nonCooperative.releaseOne(image: makeTestImage(width: 100, height: 80))
        }
        #expect(await eventuallyAsync { await service.lingeringWorkerCount() == 0 })
    }

    private func fillLingeringWorkers(
        service: MCPToolService,
        scheduler: ManualTimeoutScheduler,
        capturer: FakeScreenCapturer
    ) async throws {
        for iteration in 1 ... 4 {
            let task = Task { await service.callTool(input: makeCaptureInput(), negotiatedVersion: "2025-06-18") }
            let active = await eventuallyAsync {
                await service.activeSlotCount() == 1 && capturer.callCount == iteration
            }
            #expect(active)
            scheduler.fireMatching(delay: 60)
            let timedOut = await task.value
            #expect(directToolResultCode(timedOut) == "tool_timeout")
            #expect(await service.lingeringWorkerCount() == iteration)
        }
    }

    @Test("cancelAllActive cancels active slots immediately and handles disable/rotation worker teardown")
    func cancelAllActiveReleasesResources() async {
        let gate = GateBox()
        let capturer = FakeScreenCapturer()
        capturer.setHandler { _ in
            await gate.wait()
            return makeTestImage(width: 64, height: 64)
        }
        let harness = await MCPToolHarness()
        let service = MCPToolService(
            screenCapturer: capturer,
            ocrRecognizer: harness.ocr,
            permissionProvider: harness.permission,
            snapshotProvider: harness.snapshotProvider,
            sessionStateProvider: harness.sessionState
        )
        let task = Task { await service.callTool(input: makeCaptureInput(), negotiatedVersion: "2025-06-18") }
        let mcpCheck20 = await eventuallyAsync { await service.activeSlotCount() == 1 }
        #expect(mcpCheck20)
        await service.cancelAllActive()
        let data = await task.value
        #expect(directToolResultCode(data) == "cancelled")
        let mcpCheck21 = await service.activeSlotCount() == 0
        #expect(mcpCheck21)
        gate.release()
        let mcpCheck22 = await eventuallyAsync {
            let lingering = await service.lingeringWorkerCount()
            let slots = await service.activeSlotCount()
            return lingering == 0 && slots == 0
        }
        #expect(mcpCheck22)
    }
}

private func httpBodyOf(_ data: Data) -> Data {
    let start = data.range(of: Data("\r\n\r\n".utf8))?.upperBound ?? 0
    return Data(data[start...])
}
