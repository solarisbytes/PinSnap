import CoreFoundation
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct MCPToolInputAndListTests {
    @Test("Strict static validator rejects bool/float/range/unknown-key/type failures as -32602 before capture")
    func staticValidationFailuresReturn32602() async throws {
        let harness = await MCPToolHarness()
        let badArguments = Self.badCaptureArguments
        for bad in badArguments {
            let response = await harness.callTool("capture_screen", arguments: bad, requestID: 99)
            #expect(response.status == 200)
            #expect(jsonRPCObject(from: response.body)?["result"] == nil)
            let root = try #require(jsonRPCObject(from: response.body))
            #expect((root["error"] as? [String: Any])?["code"] as? Int == -32602)
        }
        for toolName in ["capture_screen", "ocr_screen"] {
            for key in ["path", "output", "dir", "script", "exec"] {
                let badKey = await harness.callTool(toolName, arguments: ["displayID": 1, key: "x"])
                let root = try #require(jsonRPCObject(from: badKey.body))
                #expect((root["error"] as? [String: Any])?["code"] as? Int == -32602, "Key \(key) on \(toolName)")
            }
        }
        let listExtra = await harness.callTool("list_displays", arguments: ["displayID": 1])
        #expect((jsonRPCObject(from: listExtra.body)?["error"] as? [String: Any])?["code"] as? Int == -32602)
        #expect(harness.capturer.callCount == 0)
        #expect(harness.ocr.callCount == 0)
        let mcpCheck1 = await harness.service.activeSlotCount() == 0
        #expect(mcpCheck1)

        // Valid boundary values and defaults pass pure validator
        let defaults = try MCPToolInputValidator.validate(toolName: "capture_screen", arguments: ["displayID": 1])
        guard case let .captureScreen(defaultsInput) = defaults else {
            Issue.record("Expected capture input")
            return
        }
        #expect(defaultsInput.format == .png)
        #expect(defaultsInput.maxLongEdge == 2048)
        #expect(defaultsInput.jpegQuality == 0.85)
        _ = try MCPToolInputValidator.validate(
            toolName: "capture_screen",
            arguments: ["displayID": Int64(UInt32.max), "maxLongEdge": 256, "format": "jpeg", "jpegQuality": 0.3]
        )
    }

    @Test("Runtime business failures are isError:true tool results with codes and zero capture calls")
    func runtimeBusinessErrors() async throws {
        let harness = await MCPToolHarness()
        let missing = await harness.callTool("capture_screen", arguments: ["displayID": 999])
        #expect(missing.status == 200)
        #expect(toolErrorCode(from: missing.body) == "display_not_found")
        let missingResult = try #require(toolResultObject(from: missing.body))
        let isError = try #require(missingResult["isError"] as? NSNumber)
        #expect(isError.boolValue)
        #expect(missingResult["structuredContent"] == nil)

        let tinyOverflowX = await harness.callTool("capture_screen", arguments: [
            "displayID": 1, "rect": ["x": 1430, "y": 0, "width": 10.0001, "height": 10]
        ])
        #expect(toolErrorCode(from: tinyOverflowX.body) == "invalid_region")
        let tinyOverflowY = await harness.callTool("ocr_screen", arguments: [
            "displayID": 1, "rect": ["x": 0, "y": 890, "width": 10, "height": 10.0001]
        ])
        #expect(toolErrorCode(from: tinyOverflowY.body) == "invalid_region")
        #expect(harness.capturer.callCount == 0)

        let edgeError = try #require(toolErrorPayload(tinyOverflowX))
        #expect(edgeError["bounds"] != nil)

        // Exact boundary without epsilon passes and captures once
        let exact = await harness.callTool("capture_screen", arguments: [
            "displayID": 1, "rect": ["x": 0, "y": 0, "width": 1440, "height": 900], "maxLongEdge": 4096
        ])
        #expect(toolErrorCode(from: exact.body) == nil)
        #expect(harness.capturer.callCount == 1)
    }

    @Test("Display-local top-left to local AppKit conversion and pixelCropRect at negative origins & 1x/1.5x/2x")
    func coordinateMathNegativeOriginScales() {
        let region = MCPRegionInput(originX: 10, originY: 20, width: 300, height: 100)
        // Negative global frame (-1920, -400, 1280x1024): display-local top-left ignores global origin offset
        let localAppKit = MCPToolInputValidator.localAppKitRect(for: region, screenPointHeight: 1024)
        #expect(localAppKit == CGRect(x: 10, y: 904, width: 300, height: 100))
        #expect(region.dictionary()["x"] as? Double == 10)

        for scale in [1.0, 1.5, 2.0] {
            let pixelSize = CGSize(width: 1280 * scale, height: 1024 * scale)
            let crop = CoordinateConverter.pixelCropRect(
                forLocalAppKit: localAppKit,
                screenSize: CGSize(width: 1280, height: 1024),
                imagePixelSize: pixelSize
            )
            #expect(crop.minX >= 0 && crop.maxX <= pixelSize.width)
            #expect(crop.minY >= 0 && crop.maxY <= pixelSize.height)
            #expect(abs(crop.width - 300 * scale) < 2)
            #expect(abs(crop.height - 100 * scale) < 2)
            // Top-left expected pixel origin: x = 10*scale, topOffset = 20*scale
            #expect(abs(crop.minX - 10 * scale) <= 1)
            #expect(abs(crop.minY - 20 * scale) <= 1)
        }
    }

    @Test("list_displays sorts shuffled snapshots by displayID, matches schema, works when locked, omits pixelWidth")
    func listDisplaysOrderingAndSchema() async throws {
        let shuffled = [
            CaptureScreenSnapshot(
                frame: CGRect(x: -1920, y: -400, width: 1280, height: 1024),
                scale: 1.5,
                displayID: 7
            ),
            CaptureScreenSnapshot(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2, displayID: 1)
        ]
        let harness = await MCPToolHarness(snapshots: shuffled, permissionGranted: false, sessionActive: false)
        let response = await harness.callTool("list_displays")
        let result = try #require(toolResultObject(from: response.body))
        #expect((result["isError"] as? NSNumber)?.boolValue == false)
        let structured = try #require(result["structuredContent"] as? [String: Any])
        #expect(structured["coordinateSpace"] as? String == "display-local-top-left-points")
        #expect((structured["sessionActive"] as? NSNumber)?.boolValue == false)
        #expect((structured["screenRecordingGranted"] as? NSNumber)?.boolValue == false)
        let displays = try #require(structured["displays"] as? [[String: Any]])
        #expect(displays.compactMap { ($0["displayID"] as? NSNumber)?.intValue } == [1, 7])
        for item in displays {
            #expect(item["pixelWidth"] == nil)
            #expect(item["nominalPixelWidth"] != nil && item["nominalPixelHeight"] != nil)
        }
        let second = try #require(displays.first { ($0["displayID"] as? NSNumber)?.uint32Value == 7 })
        let expectedQuartz = CoordinateConverter.quartzRect(
            fromAppKit: CGRect(x: -1920, y: -400, width: 1280, height: 1024),
            primaryMaxY: 900
        )
        let quartz = try #require(second["quartzGlobalFramePoints"] as? [String: Any])
        #expect((quartz["x"] as? NSNumber)?.doubleValue == Double(expectedQuartz.origin.x), "quartz dict: \(quartz)")
        #expect((quartz["y"] as? NSNumber)?.doubleValue == Double(expectedQuartz.origin.y), "quartz dict: \(quartz)")
        #expect((second["nominalPixelWidth"] as? NSNumber)?.intValue == Int((1280.0 * 1.5).rounded()))
        #expect(harness.capturer.callCount == 0 && harness.ocr.callCount == 0)

        try await assertListSchemaMatches(harness: harness, structured: structured)

        // On 2025-03-26 list_displays omits structuredContent but content text still carries full metadata
        let harness326 = await MCPToolHarness(negotiatedVersion: "2025-03-26")
        let r326 = await harness326.callTool("list_displays")
        let res326 = try #require(toolResultObject(from: r326.body))
        #expect(res326["structuredContent"] == nil)
        #expect(decodeToolMetadata(res326)?["displays"] != nil)
    }

    private static var badCaptureArguments: [[String: Any]] {
        [
            ["displayID": true],
            ["displayID": false],
            ["displayID": 0],
            ["displayID": -1],
            ["displayID": 1.5],
            ["displayID": 4_294_967_296],
            ["displayID": "1"],
            [:],
            ["displayID": 1, "rect": ["x": -0.1, "y": 0, "width": 10, "height": 10]],
            ["displayID": 1, "rect": ["x": 0, "y": -1, "width": 10, "height": 10]],
            ["displayID": 1, "rect": ["x": 0, "y": 0, "width": 0.5, "height": 10]],
            ["displayID": 1, "rect": ["x": 0, "y": 0, "width": 10, "height": 0]],
            ["displayID": 1, "rect": ["x": "0", "y": 0, "width": 10, "height": 10]],
            ["displayID": 1, "rect": ["x": 0, "y": 0, "width": 10]],
            ["displayID": 1, "rect": ["x": 0, "y": 0, "width": 10, "height": 10, "extra": 1]],
            ["displayID": 1, "rect": ["x": 32768.1, "y": 0, "width": 10, "height": 10]],
            ["displayID": 1, "maxLongEdge": 255],
            ["displayID": 1, "maxLongEdge": 4097],
            ["displayID": 1, "maxLongEdge": 500.5],
            ["displayID": 1, "format": "tiff"],
            ["displayID": 1, "format": "heic"],
            ["displayID": 1, "jpegQuality": 0.29, "format": "jpeg"],
            ["displayID": 1, "jpegQuality": 1.01, "format": "jpeg"],
            ["displayID": 1, "jpegQuality": 0.8],
            ["displayID": 1, "jpegQuality": 0.8, "format": "png"]
        ]
    }

    private func assertListSchemaMatches(harness: MCPToolHarness, structured: [String: Any]) async throws {
        // Schema match for list_displays item fields on 2025-06-18 tools/list
        let listResponse = try #require(await sendThroughParser(
            mcpHTTPRequestData(sessionID: harness.sessionID, bodyObject: [
                "jsonrpc": "2.0", "id": 2, "method": "tools/list"
            ]),
            processor: harness.processor
        ))
        let tools =
            try #require((jsonRPCObject(
                from: listResponse
                    .body
            )?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let listTool = try #require(tools.first { $0["name"] as? String == "list_displays" })
        let outputSchema = try #require(listTool["outputSchema"] as? [String: Any])
        let props = try #require(outputSchema["properties"] as? [String: Any])
        #expect(Set(props.keys) == Set(structured.keys))
    }
}

private func toolErrorPayload(_ response: (status: Int, body: Data)) -> [String: Any]? {
    decodeToolErrorPayload(toolResultObject(from: response.body))
}
