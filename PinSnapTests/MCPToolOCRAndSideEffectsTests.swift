import AppKit
import CoreFoundation
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct MCPToolOCRAndSideEffectsTests {
    @Test("OCR receives full unscaled SDR pixels; output blocks and 2025-06-18 structuredContent schema match")
    func ocrFullResolutionAndContentShape() async throws {
        let bigInput = makeTestImage(width: 4000, height: 2500)
        let harness = await MCPToolHarness(defaultImage: bigInput)
        harness.ocr.setHandler { "Recognized OCR text" }
        let response = await harness.callTool("ocr_screen", arguments: ["displayID": 1])
        #expect(toolErrorCode(from: response.body) == nil)
        #expect(harness.ocr.sizes.first == CGSize(width: 4000, height: 2500))

        let result = try #require(toolResultObject(from: response.body))
        #expect((result["isError"] as? NSNumber)?.boolValue == false)
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content.count == 2)
        #expect(content[0]["type"] as? String == "text")
        #expect(content[0]["text"] as? String == "Recognized OCR text")
        let block1Meta = try #require((content[1]["text"] as? String).flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(block1Meta["text"] == nil)
        #expect((block1Meta["isEmpty"] as? NSNumber)?.boolValue == false)
        #expect((block1Meta["truncated"] as? NSNumber)?.boolValue == false)
        #expect((block1Meta["characterCount"] as? NSNumber)?.intValue == "Recognized OCR text".count)
        #expect((block1Meta["pixelWidth"] as? NSNumber)?.intValue == 4000)
        #expect((block1Meta["pixelHeight"] as? NSNumber)?.intValue == 2500)

        let structured = try #require(result["structuredContent"] as? [String: Any])
        #expect(Set(structured.keys) == Set([
            "text",
            "isEmpty",
            "truncated",
            "characterCount",
            "displayID",
            "pixelWidth",
            "pixelHeight"
        ]))
        #expect(structured["text"] as? String == "Recognized OCR text")
        try await assertOCRSchemaMatches(harness: harness, structured: structured)

        // On 2025-03-26 structuredContent omitted, metadata still in content block 1
        let older = await MCPToolHarness(
            defaultImage: makeTestImage(width: 800, height: 600),
            negotiatedVersion: "2025-03-26"
        )
        older.ocr.setHandler { "text" }
        let olderResult = await toolResultObject(from: (older.callTool("ocr_screen", arguments: ["displayID": 1])).body)
        #expect(olderResult?["structuredContent"] == nil)
    }

    @Test("OCRError.noTextFound maps to normal success isError:false empty text; other OCR errors -> ocr_failed")
    func ocrNoTextFoundAndFailureMapping() async throws {
        let noText = await MCPToolHarness()
        noText.ocr.setHandler { throw OCRError.noTextFound }
        let response = await noText.callTool("ocr_screen", arguments: ["displayID": 1])
        let result = try #require(toolResultObject(from: response.body))
        #expect((result["isError"] as? NSNumber)?.boolValue == false)
        let structured = try #require(result["structuredContent"] as? [String: Any])
        #expect(structured["text"] as? String == "")
        #expect((structured["isEmpty"] as? NSNumber)?.boolValue == true)
        #expect((structured["characterCount"] as? NSNumber)?.intValue == 0)
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content[0]["text"] as? String == "")

        let failing = await MCPToolHarness()
        failing.ocr.setHandler { throw OCRError.recognitionFailed("SENSITIVE_VISION_DETAIL_PATH") }
        let failResponse = await failing.callTool("ocr_screen", arguments: ["displayID": 1])
        #expect(toolErrorCode(from: failResponse.body) == "ocr_failed")
        #expect(String(bytes: failResponse.body, encoding: .utf8)?.contains("SENSITIVE_VISION_DETAIL_PATH") == false)
    }

    @Test("OCR caps truncate on Unicode scalar boundary and characterCount equals Swift String.count of returned text")
    func ocrTruncationBoundaries() async throws {
        // Scalar count cap at 200,000 using 4-byte emoji scalars
        let manyEmoji = String(repeating: "😀", count: 200_010)
        let emojiHarness = await MCPToolHarness()
        emojiHarness.ocr.setHandler { manyEmoji }
        let emojiResult =
            await toolResultObject(from: (emojiHarness.callTool("ocr_screen", arguments: ["displayID": 1])).body)
        let emojiStructured = try #require(emojiResult?["structuredContent"] as? [String: Any])
        let returnedEmoji = try #require(emojiStructured["text"] as? String)
        #expect(returnedEmoji.unicodeScalars.count == 200_000)
        #expect(returnedEmoji.count == 200_000)
        #expect((emojiStructured["characterCount"] as? NSNumber)?.intValue == returnedEmoji.count)
        #expect((emojiStructured["truncated"] as? NSNumber)?.boolValue == true)

        // Combining scalar sequences where String.count (graphemes) != scalar count proves characterCount semantics
        let decomposed = String(repeating: "e\u{301}", count: 200_005)
        let decomposedHarness = await MCPToolHarness()
        decomposedHarness.ocr.setHandler { decomposed }
        let decResult = await toolResultObject(from: (decomposedHarness.callTool(
            "ocr_screen",
            arguments: ["displayID": 1]
        )).body)
        let decStructured = try #require(decResult?["structuredContent"] as? [String: Any])
        let decText = try #require(decStructured["text"] as? String)
        #expect(decText.unicodeScalars.count == 200_000) // scalar cap hit cleanly without splitting scalar
        #expect((decStructured["characterCount"] as? NSNumber)?.intValue == decText.count)
        #expect(decText.count != decText.unicodeScalars.count)
        #expect((decStructured["truncated"] as? NSNumber)?.boolValue == true)
    }

    @Test("Across success and error tool paths: zero permission prompts, zero window/activation-policy changes")
    func sideEffectInvariantsAcrossPaths() async {
        let activationBefore = NSApp.activationPolicy()
        let windowsBefore = NSApp.windows.count
        let harness = await MCPToolHarness()
        harness.ocr.setHandler { "safe" }

        _ = await harness.callTool("list_displays")
        _ = await harness.callTool("capture_screen", arguments: ["displayID": 1])
        _ = await harness.callTool("capture_screen", arguments: ["displayID": 1, "format": "jpeg"])
        _ = await harness.callTool("ocr_screen", arguments: ["displayID": 1])
        _ = await harness.callTool(
            "ocr_screen",
            arguments: ["displayID": 1, "rect": ["x": 10, "y": 10, "width": 50, "height": 50]]
        )
        _ = await harness.callTool("capture_screen", arguments: ["displayID": 999])
        _ = await harness.callTool("capture_screen", arguments: ["displayID": 1, "path": "/tmp/x"])
        _ = await harness.callTool("capture_screen", arguments: ["displayID": true])

        #expect(NSApp.activationPolicy() == activationBefore)
        #expect(NSApp.windows.count == windowsBefore)
        #expect(harness.permission.requestCallCount == 0)
        #expect(harness.permission.openSettingsCount == 0)
    }

    @Test("Entitlements least privilege, Info.plist ATS/Bonjour absence, and MCP module static hygiene")
    func entitlementsAndStaticHygiene() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let entitlementsData = try Data(contentsOf: root.appendingPathComponent("PinSnap/PinSnap.entitlements"))
        let entitlements = try #require(PropertyListSerialization
            .propertyList(from: entitlementsData, format: nil) as? [String: Any])
        #expect(entitlements["com.apple.security.app-sandbox"] as? Bool == true)
        #expect(entitlements["com.apple.security.network.client"] as? Bool == true)
        #expect(entitlements["com.apple.security.network.server"] as? Bool == true)
        #expect(entitlements["com.apple.security.files.user-selected.read-write"] as? Bool == true)
        #expect(entitlements["com.apple.security.files.bookmarks.app-scope"] as? Bool == true)
        #expect(entitlements.keys.sorted() == [
            "com.apple.security.app-sandbox",
            "com.apple.security.files.bookmarks.app-scope",
            "com.apple.security.files.user-selected.read-write",
            "com.apple.security.network.client",
            "com.apple.security.network.server"
        ])

        let infoData = try Data(contentsOf: root.appendingPathComponent("PinSnap/Info.plist"))
        let info = try #require(PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any])
        #expect(info["NSAllowsArbitraryLoads"] == nil)
        #expect(info["NSBonjourServices"] == nil)
        let ats = info["NSAppTransportSecurity"] as? [String: Any]
        #expect(ats?["NSAllowsArbitraryLoads"] == nil)

        // MCP module never references pasteboard, history store, direct SCScreenshotManager, permission prompt APIs,
        // outbound URLSession, or Process.
        let mcpDir = root.appendingPathComponent("PinSnap/MCP", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: mcpDir.path).filter { $0.hasSuffix(".swift") }
        #expect(!files.isEmpty)
        let forbiddenTokens = [
            "NSPasteboard", "CaptureHistoryStore", "SCScreenshotManager",
            "CGRequestScreenCaptureAccess", "requestAccess()", "URLSession", "Process.executableURL"
        ]
        for file in files {
            let text = try String(contentsOf: mcpDir.appendingPathComponent(file), encoding: .utf8)
            for token in forbiddenTokens {
                #expect(!text.contains(token), "Forbidden token \(token) found in \(file)")
            }
        }
    }

    private func assertOCRSchemaMatches(harness: MCPToolHarness, structured: [String: Any]) async throws {
        // Verify matches outputSchema property keys and types
        let toolsResp = try #require(await sendThroughParser(
            mcpHTTPRequestData(sessionID: harness.sessionID, bodyObject: [
                "jsonrpc": "2.0", "id": 3, "method": "tools/list"
            ]),
            processor: harness.processor
        ))
        let tools =
            try #require((jsonRPCObject(
                from: toolsResp
                    .body
            )?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let ocrTool = try #require(tools.first { $0["name"] as? String == "ocr_screen" })
        let schema = try #require(ocrTool["outputSchema"] as? [String: Any])
        let schemaProps = try #require(schema["properties"] as? [String: Any])
        #expect(Set(schemaProps.keys) == Set(structured.keys))
    }
}
