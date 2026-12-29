import CoreGraphics
import Foundation
import os
@testable import PinSnap
import Testing

private actor R1MCPAsyncLatch {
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

private final class R1GatedListener: MCPSocketListener, @unchecked Sendable {
    private let lock = NSLock()
    private let teardownGate: R1MCPAsyncLatch?
    private let teardownEntered = R1MCPAsyncLatch()
    private var onConnection: (@Sendable (any MCPSocketConnection) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    let port: Int

    init(port: Int, teardownGate: R1MCPAsyncLatch? = nil) {
        self.port = port
        self.teardownGate = teardownGate
    }

    func start(
        onConnection: @escaping @Sendable (any MCPSocketConnection) -> Void,
        onEvent _: @escaping @Sendable (MCPSocketListenerEvent) -> Void
    ) async throws -> UInt16 {
        lock.withLock { self.startCount += 1 }
        lock.withLock { self.onConnection = onConnection }
        return UInt16(port)
    }

    func stop() {
        lock.withLock { stopCount += 1 }
    }

    func waitUntilStopped() async {
        guard let teardownGate else { return }
        await teardownEntered.signal()
        await teardownGate.wait()
    }

    func waitUntilTeardownEntered() async {
        await teardownEntered.wait()
    }

    func emitConnection(_ connection: FakeMCPSocketConnection) {
        let handler = lock.withLock { onConnection }
        handler?(connection)
    }
}

@MainActor
private final class R1SessionActivityBox: ScreenSessionStateProviding {
    private let lock = NSLock()
    private var active: Bool
    init(_ active: Bool) { self.active = active }
    var isSessionActive: Bool { lock.withLock { active } }
    func set(_ value: Bool) { lock.withLock { active = value } }
}

struct RoundOneMCPRegressionTests {
    private func makeSessionProcessor() -> (MCPRequestProcessor, String) {
        let box = MCPTokenBox()
        box.update(testMCPToken)
        let processor = MCPRequestProcessor(
            tokenBox: box,
            sessionRegistry: MCPSessionRegistry(),
            toolExecutor: FakeMCPToolExecutor()
        )
        return (processor, "")
    }

    @Test("R1-13 DELETE with mismatched or duplicate MCP-Protocol-Version returns 400 and preserves session")
    func deleteValidatesProtocolVersionBeforeTerminating() async throws {
        let (processor, _) = makeSessionProcessor()
        let initResult = try #require(await sendThroughParser(
            mcpHTTPRequestData(bodyObject: mcpInitBody()),
            processor: processor
        ))
        #expect(initResult.status == 200)
        let sessionID = try #require(headerValue("Mcp-Session-Id", in: initResult.headers))
        let negotiated = "2025-06-18"

        let mismatch = try #require(await sendThroughParser(
            mcpHTTPRequestData(
                method: "DELETE", token: testMCPToken, sessionID: sessionID,
                protocolVersion: "2024-11-05", bodyObject: nil
            ),
            processor: processor
        ))
        #expect(mismatch.status == 400)
        #expect(await pingStatus(processor, sessionID) == 200)

        let duplicate = try #require(await sendThroughParser(
            mcpHTTPRequestData(
                method: "DELETE", token: testMCPToken, sessionID: sessionID,
                extraHeaders: [
                    ("MCP-Protocol-Version", negotiated),
                    ("MCP-Protocol-Version", negotiated)
                ],
                bodyObject: nil
            ),
            processor: processor
        ))
        #expect(duplicate.status == 400)
        #expect(await pingStatus(processor, sessionID) == 200)

        let validDelete = try #require(await sendThroughParser(
            mcpHTTPRequestData(
                method: "DELETE", token: testMCPToken, sessionID: sessionID,
                protocolVersion: negotiated, bodyObject: nil
            ),
            processor: processor
        ))
        #expect(validDelete.status == 204)
        #expect(await pingStatus(processor, sessionID) == 404)
    }

    private func pingStatus(_ processor: MCPRequestProcessor, _ sessionID: String) async -> Int {
        let response = await sendThroughParser(
            mcpHTTPRequestData(
                sessionID: sessionID, protocolVersion: "2025-06-18",
                bodyObject: ["jsonrpc": "2.0", "id": 99, "method": "ping"]
            ),
            processor: processor
        )
        return response?.status ?? 0
    }

    @Test("R1-16 HEAD /mcp 405 serialized response contains status/headers only and zero body bytes")
    func head405SerializedHasEmptyBody() async throws {
        let (processor, _) = makeSessionProcessor()
        var parser = MCPHTTPParser()
        guard case let .complete(request) = parser.feed(mcpHTTPRequestData(method: "HEAD", bodyObject: nil)) else {
            Issue.record("HEAD request should parse")
            return
        }
        let response = await processor.handle(request: request, boundPort: 43789)
        #expect(response.status == 405)
        let raw = response.serializedData()
        let separator = Data("\r\n\r\n".utf8)
        let range = try #require(raw.range(of: separator))
        #expect(Data(raw[range.upperBound...]).isEmpty)
        #expect(httpStatusAndBody(raw).status == 405)
        let headString = try #require(String(data: Data(raw[..<range.upperBound]), encoding: .utf8))
        #expect(headString.contains("Content-Length: 0"))
        #expect(!headString.lowercased().contains("access-control-allow"))
    }

    private func makeController(
        factoryStorage: OSAllocatedUnfairLock<[R1GatedListener]>,
        teardownGateForPort: @escaping @Sendable (Int) -> R1MCPAsyncLatch? = { _ in nil }
    ) -> MCPServerController {
        MCPServerController(
            tokenStore: FakeTokenStore(initialToken: testMCPToken),
            configuredPort: 5000,
            sessionRegistry: MCPSessionRegistry(),
            toolExecutor: FakeMCPToolExecutor(),
            makeListener: { port in
                let listener = R1GatedListener(port: port, teardownGate: teardownGateForPort(port))
                factoryStorage.withLock { $0.append(listener) }
                return listener
            }
        )
    }

    @Test("R1-14 superseded port-change stop tail cannot restart stale port or overwrite newer disable intent")
    func portChangeSupersededByDisableConvergesToDisabled() async throws {
        let storage = OSAllocatedUnfairLock<[R1GatedListener]>(initialState: [])
        let gate = R1MCPAsyncLatch()
        let controller = makeController(
            factoryStorage: storage,
            teardownGateForPort: { port in port == 5000 ? gate : nil }
        )
        await controller.applyConfiguration(enabled: true, port: 5000)
        #expect(await controller.currentState() == .running(port: 5000))

        let portTask = Task {
            await controller.applyConfiguration(enabled: true, port: 5001)
        }
        let listeners = storage.withLock { $0 }
        let firstListener = try #require(listeners.first)
        await firstListener.waitUntilTeardownEntered()

        let disableTask = Task {
            await controller.applyConfiguration(enabled: false, port: 5002)
        }
        // Yield so disable intent is registered on actor before old teardown completes.
        for _ in 0 ..< 10 { await Task.yield() }
        await gate.signal()
        await portTask.value
        await disableTask.value

        #expect(await controller.currentState() == .stopped)
        #expect(await controller.currentConfiguredPort() == 5002)
        #expect(storage.withLock { $0.map(\.port) } == [5000])
    }

    @Test("R1-14 superseded stop tail cannot clear newer start token or prevent running on new port")
    func stopSupersededByNewStartKeepsTokenAndBindsNewPort() async throws {
        let gated = R1MCPAsyncLatch()
        let storage = OSAllocatedUnfairLock<[R1GatedListener]>(initialState: [])
        let controller = makeController(
            factoryStorage: storage,
            teardownGateForPort: { port in port == 5000 ? gated : nil }
        )
        await controller.start()
        let oldListener = try #require(storage.withLock { $0.first })
        let stopTask = Task { await controller.stop() }
        await oldListener.waitUntilTeardownEntered()

        let startTask = Task {
            await controller.applyConfiguration(enabled: true, port: 5003)
        }
        for _ in 0 ..< 10 { await Task.yield() }
        await gated.signal()
        await stopTask.value
        await startTask.value

        #expect(await controller.currentState() == .running(port: 5003))
        #expect(await controller.currentConfiguredPort() == 5003)
        #expect(storage.withLock { $0.map(\.port) } == [5000, 5003])

        // Auth tokenBox still holds active token: authenticated initialize over the new listener returns 200.
        let newListener = try #require(storage.withLock { $0.last })
        let connection = FakeMCPSocketConnection()
        newListener.emitConnection(connection)
        _ = connection.feed(mcpHTTPRequestData(
            host: "127.0.0.1:5003", token: testMCPToken, bodyObject: mcpInitBody()
        ))
        #expect(await eventually { connection.sendCount == 1 })
        #expect(httpStatusAndBody(connection.sentData).status == 200)
        await controller.stop()
    }

    @MainActor
    @Test("R1-14 AppDelegate MainActor chained Saves preserve submission order into controller")
    func mainActorPreferenceTaskChainingPreservesOrder() async {
        let storage = OSAllocatedUnfairLock<[R1GatedListener]>(initialState: [])
        let controller = makeController(factoryStorage: storage)
        let appDelegate = AppDelegate()
        appDelegate.mcpServerController = controller

        appDelegate.applyMCPServerPreferences(MCPPreferences(enabled: true, port: 5101))
        appDelegate.applyMCPServerPreferences(MCPPreferences(enabled: false, port: 5102))
        await appDelegate.mcpPreferenceTask?.value

        #expect(await controller.currentState() == .stopped)
        #expect(await controller.currentConfiguredPort() == 5102)
    }

    @MainActor
    @Test("R1-15 capture discards image with screen_locked_or_inactive when session locks mid-capture")
    func captureDiscardsImageWhenSessionLocks() async throws {
        let activity = R1SessionActivityBox(true)
        let capturer = FakeScreenCapturer(defaultImage: makeTestImage(width: 32, height: 24))
        capturer.setHandler { _ in
            await MainActor.run { activity.set(false) }
            return makeTestImage(width: 32, height: 24)
        }
        let deps = makeWorkerDependencies(activity: activity, capturer: capturer, ocr: FakeOCRRecognizer())
        let input = try MCPToolInputValidator.validate(toolName: "capture_screen", arguments: ["displayID": 1])
        let outcome = await MCPWorkerExecutor.runCaptureOrOCR(
            dependencies: deps, input: input, negotiatedVersion: "2025-06-18", captureEmitsStructured: true
        )
        guard case let .result(data) = outcome else {
            Issue.record("Expected capture tool error result")
            return
        }
        try assertScreenLockedToolResult(data, forbiddenText: nil)
    }

    @MainActor
    @Test("R1-15 OCR discards text with screen_locked_or_inactive when session locks during OCR")
    func ocrDiscardsTextWhenSessionLocks() async throws {
        let activity = R1SessionActivityBox(true)
        let ocr = FakeOCRRecognizer()
        ocr.setHandler {
            await MainActor.run { activity.set(false) }
            return "SENSITIVE_OCR_TEXT_SHOULD_NOT_LEAK"
        }
        let deps = makeWorkerDependencies(
            activity: activity,
            capturer: FakeScreenCapturer(defaultImage: makeTestImage(width: 32, height: 24)),
            ocr: ocr
        )
        let input = try MCPToolInputValidator.validate(toolName: "ocr_screen", arguments: ["displayID": 1])
        let outcome = await MCPWorkerExecutor.runCaptureOrOCR(
            dependencies: deps, input: input, negotiatedVersion: "2025-06-18", captureEmitsStructured: true
        )
        guard case let .result(data) = outcome else {
            Issue.record("Expected OCR error result")
            return
        }
        try assertScreenLockedToolResult(data, forbiddenText: "SENSITIVE_OCR_TEXT_SHOULD_NOT_LEAK")
    }

    @MainActor
    private func makeWorkerDependencies(
        activity: R1SessionActivityBox,
        capturer: FakeScreenCapturer,
        ocr: FakeOCRRecognizer
    ) -> MCPToolWorkerDependencies {
        MCPToolWorkerDependencies(
            screenCapturer: capturer,
            ocrRecognizer: ocr,
            permissionProvider: FakeMCPPermissionProvider(granted: true),
            snapshotProvider: FakeMCPSnapshotProvider(context: MCPScreenContext(
                snapshots: [CaptureScreenSnapshot(
                    frame: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 1, displayID: 1
                )],
                primaryMaxY: 100,
                windowNumbers: []
            )),
            sessionStateProvider: activity,
            extraExclusionProvider: { [] },
            imageEncoder: { image, format, quality in try ImageExportEncoder.encode(
                image,
                format: format,
                quality: quality
            ) },
            imageResizer: { image, _ in image }
        )
    }

    private func assertScreenLockedToolResult(_ data: Data, forbiddenText: String?) throws {
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["isError"] as? Bool == true)
        #expect(root["structuredContent"] == nil)
        let content = try #require(root["content"] as? [[String: Any]])
        #expect(content.allSatisfy { $0["type"] as? String == "text" })
        #expect(!content.contains { ($0["type"] as? String) == "image" })
        let firstText = try #require(content.first?["text"] as? String)
        let payload = try #require(
            try JSONSerialization.jsonObject(with: Data(firstText.utf8)) as? [String: Any]
        )
        #expect(payload["code"] as? String == "screen_locked_or_inactive")
        if let forbiddenText {
            for block in content {
                #expect((block["text"] as? String ?? "").contains(forbiddenText) == false)
            }
        }
    }
}
