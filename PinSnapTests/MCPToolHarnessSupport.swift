import AppKit
import CoreGraphics
import Foundation
import os
@testable import PinSnap

final class WindowNumbersBox: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [Int]())
    init(_ value: [Int]) { storage.withLock { $0 = value } }
    func get() -> [Int] { storage.withLock { $0 } }
    func set(_ value: [Int]) { storage.withLock { $0 = value } }
}

@MainActor
struct MCPToolHarness {
    let capturer: FakeScreenCapturer
    let ocr: FakeOCRRecognizer
    let permission: FakeMCPPermissionProvider
    let snapshotProvider: FakeMCPSnapshotProvider
    let sessionState: FakeMCPSessionStateProvider
    let service: MCPToolService
    let scheduler: ManualTimeoutScheduler
    let processor: MCPRequestProcessor
    let sessionRegistry: MCPSessionRegistry
    let sessionID: String

    init(
        snapshots: [CaptureScreenSnapshot]? = nil,
        primaryMaxY: CGFloat = 900,
        windowNumbers: [Int] = [101, 202],
        extras: WindowNumbersBox = WindowNumbersBox([303, 202]),
        permissionGranted: Bool = true,
        sessionActive: Bool = true,
        defaultImage: CGImage? = nil,
        encoder: @escaping @Sendable (CGImage, ImageExportFormat, Double) throws -> Data = {
            try ImageExportEncoder.encode($0, format: $1, quality: $2)
        },
        negotiatedVersion: String = "2025-06-18",
        captureEmitsStructured: Bool = MCPToolCatalog.captureScreenEmitsStructuredContent
    ) async {
        let defaultSnapshots = [
            CaptureScreenSnapshot(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2, displayID: 1),
            CaptureScreenSnapshot(frame: CGRect(x: -1920, y: -400, width: 1280, height: 1024), scale: 1.5, displayID: 7)
        ]
        capturer = FakeScreenCapturer(defaultImage: defaultImage ?? makeTestImage(width: 400, height: 200))
        ocr = FakeOCRRecognizer()
        permission = FakeMCPPermissionProvider(granted: permissionGranted)
        snapshotProvider = FakeMCPSnapshotProvider(context: MCPScreenContext(
            snapshots: snapshots ?? defaultSnapshots,
            primaryMaxY: primaryMaxY,
            windowNumbers: windowNumbers
        ))
        sessionState = FakeMCPSessionStateProvider(active: sessionActive)
        scheduler = ManualTimeoutScheduler()
        service = MCPToolService(
            screenCapturer: capturer,
            ocrRecognizer: ocr,
            permissionProvider: permission,
            snapshotProvider: snapshotProvider,
            sessionStateProvider: sessionState,
            extraExclusionProvider: { extras.get() },
            imageEncoder: encoder,
            timeoutScheduler: scheduler
        )
        let tokenBox = MCPTokenBox()
        tokenBox.update(testMCPToken)
        let sessionRegistry = MCPSessionRegistry()
        self.sessionRegistry = sessionRegistry
        processor = MCPRequestProcessor(
            tokenBox: tokenBox,
            sessionRegistry: sessionRegistry,
            toolExecutor: service,
            captureScreenEmitsStructured: captureEmitsStructured
        )
        let initResult = await sendThroughParser(
            mcpHTTPRequestData(bodyObject: mcpInitBody(protocolVersion: negotiatedVersion)),
            processor: processor
        )
        sessionID = headerValue("Mcp-Session-Id", in: initResult?.headers ?? []) ?? ""
    }

    func callTool(
        _ name: String,
        arguments: [String: Any] = [:],
        requestID: Any = 1,
        on processorOverride: MCPRequestProcessor? = nil
    ) async -> (status: Int, body: Data) {
        let target = processorOverride ?? processor
        let response = await sendThroughParser(
            mcpHTTPRequestData(sessionID: sessionID, bodyObject: [
                "jsonrpc": "2.0", "id": requestID, "method": "tools/call",
                "params": ["name": name, "arguments": arguments]
            ]),
            processor: target
        )
        return (response?.status ?? 0, response?.body ?? Data())
    }
}

func decodeToolMetadata(_ callResult: [String: Any]?) -> [String: Any]? {
    guard let content = callResult?["content"] as? [[String: Any]],
          let text = content.last?["text"] as? String,
          let data = text.data(using: .utf8)
    else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

func decodeToolErrorPayload(_ callResult: [String: Any]?) -> [String: Any]? {
    guard let content = callResult?["content"] as? [[String: Any]],
          let text = content.first?["text"] as? String,
          let data = text.data(using: .utf8)
    else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}
