import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing

@MainActor
struct MCPToolExecutionTests {
    @Test("Permission denied and locked session refuse capture/OCR without requestAccess or capture calls")
    func permissionAndLockGates() async throws {
        let noPermission = await MCPToolHarness(permissionGranted: false)
        for tool in ["capture_screen", "ocr_screen"] {
            let result = await noPermission.callTool(tool, arguments: ["displayID": 1])
            #expect(toolErrorCode(from: result.body) == "screen_recording_permission_denied")
        }
        #expect(noPermission.permission.requestCallCount == 0)
        #expect(noPermission.permission.openSettingsCount == 0)
        #expect(noPermission.capturer.callCount == 0)
        #expect(noPermission.ocr.callCount == 0)

        let locked = await MCPToolHarness(sessionActive: false)
        for tool in ["capture_screen", "ocr_screen"] {
            let result = await locked.callTool(tool, arguments: ["displayID": 1])
            #expect(toolErrorCode(from: result.body) == "screen_locked_or_inactive")
        }
        #expect(locked.capturer.callCount == 0)
        #expect(locked.ocr.callCount == 0)
        let list = await locked.callTool("list_displays")
        #expect(toolErrorCode(from: list.body) == nil)
        let listStructured = try #require(toolResultObject(from: list.body)?["structuredContent"] as? [String: Any])
        #expect((listStructured["sessionActive"] as? NSNumber)?.boolValue == false)

        // Revocation mid-capture maps to permission denied, never raw capture_failed error dump
        let revoked = await MCPToolHarness()
        let permRef = revoked.permission
        revoked.capturer.setHandler { _ in
            await MainActor.run { permRef.isGranted = false }
            throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "SECRET_PATH_/Users/private"])
        }
        let revokedResult = await revoked.callTool("capture_screen", arguments: ["displayID": 1])
        #expect(toolErrorCode(from: revokedResult.body) == "screen_recording_permission_denied")
        #expect(String(bytes: revokedResult.body, encoding: .utf8)?.contains("SECRET_PATH") == false)

        let failingCapture = await MCPToolHarness()
        failingCapture.capturer.setHandler { _ in
            throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "SECRET_NSError_DESC"])
        }
        let failResult = await failingCapture.callTool("capture_screen", arguments: ["displayID": 1])
        #expect(toolErrorCode(from: failResult.body) == "capture_failed")
        #expect(String(bytes: failResult.body, encoding: .utf8)?.contains("SECRET_NSError_DESC") == false)
    }

    @Test("Own-window exclusion unions NSApp-window numbers with extras and refreshes on every call by displayID")
    func exclusionUnionAndDisplayMatch() async throws {
        let extras = WindowNumbersBox([303, 202])
        let shuffled = [
            CaptureScreenSnapshot(
                frame: CGRect(x: -1920, y: -400, width: 1280, height: 1024),
                scale: 1.5,
                displayID: 7
            ),
            CaptureScreenSnapshot(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2, displayID: 1)
        ]
        let harness = await MCPToolHarness(
            snapshots: shuffled,
            windowNumbers: [0, 101, -5, 202],
            extras: extras,
            defaultImage: makeTestImage(width: 1920, height: 1536)
        )
        let first = await harness.callTool("capture_screen", arguments: ["displayID": 7])
        #expect(toolErrorCode(from: first.body) == nil)
        let firstCall = try #require(harness.capturer.calls.first)
        #expect(firstCall.displayID == 7)
        #expect(firstCall.exclusions == [101, 202, 303])
        #expect(firstCall.pixelSize == CGSize(width: 1920, height: 1536))

        extras.set([404])
        let updatedContext = MCPScreenContext(
            snapshots: shuffled,
            primaryMaxY: 900,
            windowNumbers: [101, 777]
        )
        harness.snapshotProvider.context = updatedContext
        _ = await harness.callTool("capture_screen", arguments: ["displayID": 1])
        let secondCall = try #require(harness.capturer.calls.last)
        #expect(secondCall.exclusions == [101, 404, 777])
        #expect(secondCall.displayID == 1)
    }

    @Test("Non-double-crop pixel sentinel: captureRegion result returned at exact size and quadrant pixels preserved")
    func singleCropPixelSentinel() async throws {
        // Fake returns unique quadrant 400x200 already-cropped target image (corners red, green, blue, yellow)
        let sentinel = makeQuadrantImage(400, 200)
        let harness = await MCPToolHarness(
            snapshots: [CaptureScreenSnapshot(
                frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                scale: 2,
                displayID: 11
            )],
            primaryMaxY: 1080,
            defaultImage: sentinel
        )
        let rectArgs: [String: Any] = ["x": 100, "y": 50, "width": 200, "height": 100]
        let result = await harness.callTool("capture_screen", arguments: [
            "displayID": 11, "rect": rectArgs, "maxLongEdge": 4096
        ])
        #expect(toolErrorCode(from: result.body) == nil)
        let call = try #require(harness.capturer.calls.first)
        #expect(call.isRegion)
        #expect(call.localRect == CGRect(x: 100, y: 1080 - 150, width: 200, height: 100))

        let toolResult = try #require(toolResultObject(from: result.body))
        let content = try #require(toolResult["content"] as? [[String: Any]])
        #expect(content.count == 2)
        #expect(toolResult["structuredContent"] == nil) // default capture policy: no structuredContent on 2025-06-18
        let imageBlock = try #require(content.first)
        #expect(imageBlock["type"] as? String == "image")
        #expect(imageBlock["mimeType"] as? String == "image/png")
        let b64 = try #require(imageBlock["data"] as? String)
        let pngData = try #require(Data(base64Encoded: b64))
        let decoded = try #require(decodePNG(pngData))
        #expect(decoded.width == 400 && decoded.height == 200)

        // Verify corners: CGImage y=0 is top row when drawn into context origin bottom-left? Compare both directly:
        let topLeftExpected = pixelColor(sentinel, columnX: 2, yFromTop: 2)
        let topLeftActual = pixelColor(decoded, columnX: 2, yFromTop: 2)
        #expect(topLeftExpected == topLeftActual)
        for (col, row) in [(2, 2), (397, 2), (2, 197), (397, 197), (200, 100)] {
            #expect(
                pixelColor(sentinel, columnX: col, yFromTop: row) == pixelColor(decoded, columnX: col, yFromTop: row),
                "Pixel mismatch at \(col),\(row) indicates second crop corrupted image"
            )
        }
        let metadata = decodeToolMetadata(toolResult)
        #expect((metadata?["sourcePixelWidth"] as? NSNumber)?.intValue == 400)
        #expect((metadata?["pixelWidth"] as? NSNumber)?.intValue == 400)
        #expect((metadata?["regionPoints"] as? [String: Any])?["x"] as? Double == 100)
    }

    @Test("Scale formula 4000x2000 -> exact 1000x500, source vs final metadata, no upscale, full rect default")
    func scaleFormulaAndMetadata() async throws {
        let large = makeTestImage(width: 4000, height: 2000)
        let harness = await MCPToolHarness(defaultImage: large)
        let result = await harness.callTool("capture_screen", arguments: ["displayID": 1, "maxLongEdge": 1000])
        let toolResult = try #require(toolResultObject(from: result.body))
        let content = try #require(toolResult["content"] as? [[String: Any]])
        let dataB64 = try #require(content[0]["data"] as? String)
        let encoded = try #require(Data(base64Encoded: dataB64))
        let decoded = try #require(decodePNG(encoded))
        #expect(decoded.width == 1000 && decoded.height == 500)

        let metadata = try #require(decodeToolMetadata(toolResult))
        #expect((metadata["sourcePixelWidth"] as? NSNumber)?.intValue == 4000)
        #expect((metadata["sourcePixelHeight"] as? NSNumber)?.intValue == 2000)
        #expect((metadata["pixelWidth"] as? NSNumber)?.intValue == 1000)
        #expect((metadata["pixelHeight"] as? NSNumber)?.intValue == 500)
        #expect((metadata["byteCount"] as? NSNumber)?.intValue == encoded.count)
        #expect(metadata["format"] as? String == "png" && metadata["mimeType"] as? String == "image/png")
        let region = try #require(metadata["regionPoints"] as? [String: Any])
        #expect((region["width"] as? NSNumber)?.doubleValue == 1440)
        #expect((region["height"] as? NSNumber)?.doubleValue == 900)
        #expect((metadata["displayID"] as? NSNumber)?.intValue == 1)

        // JPEG mimeType + no upscale below maxLongEdge
        let smallHarness = await MCPToolHarness(defaultImage: makeTestImage(width: 400, height: 200))
        let small = await smallHarness.callTool("capture_screen", arguments: [
            "displayID": 1, "format": "jpeg", "jpegQuality": 0.9, "maxLongEdge": 1000
        ])
        let smallResult = try #require(toolResultObject(from: small.body))
        let smallContent = try #require(smallResult["content"] as? [[String: Any]])
        #expect(smallContent[0]["mimeType"] as? String == "image/jpeg")
        let smallMeta = try #require(decodeToolMetadata(smallResult))
        #expect((smallMeta["pixelWidth"] as? NSNumber)?.intValue == 400)
        #expect((smallMeta["pixelHeight"] as? NSNumber)?.intValue == 200)
    }

    @Test("Source pixel/dimension caps and >8 MiB encoder output return output_too_large without image blocks")
    func outputCaps() async throws {
        let oversizedSource = makeTestImage(width: 7000, height: 6000) // 42 MP, not filled -> lazy buffer
        let sourceHarness = await MCPToolHarness(defaultImage: oversizedSource)
        let result = await sourceHarness.callTool("capture_screen", arguments: ["displayID": 1])
        #expect(toolErrorCode(from: result.body) == "output_too_large")
        #expect(sourceHarness.ocr.callCount == 0)

        let ocrHarness = await MCPToolHarness(defaultImage: oversizedSource)
        let ocrResult = await ocrHarness.callTool("ocr_screen", arguments: ["displayID": 1])
        #expect(toolErrorCode(from: ocrResult.body) == "output_too_large")
        #expect(ocrHarness.ocr.callCount == 0)

        let wideOnly = await MCPToolHarness(defaultImage: makeTestImage(width: 32769, height: 8))
        let wideResult = await wideOnly.callTool("capture_screen", arguments: ["displayID": 1])
        #expect(toolErrorCode(from: wideResult.body) == "output_too_large")

        let bigEncoder = await MCPToolHarness(
            defaultImage: makeTestImage(width: 2000, height: 1000),
            encoder: { _, _, _ in Data(repeating: 1, count: MCPToolResultFormatting.maxEncodedBytes + 1) }
        )
        let bigResult = await bigEncoder.callTool("capture_screen", arguments: ["displayID": 1, "maxLongEdge": 1000])
        #expect(toolErrorCode(from: bigResult.body) == "output_too_large")
        let resultObj = try #require(toolResultObject(from: bigResult.body))
        let content = try #require(resultObj["content"] as? [[String: Any]])
        #expect(content.count == 1 && content[0]["type"] as? String == "text")
        let payload = try #require(decodeToolErrorPayload(resultObj))
        #expect((payload["pixelWidth"] as? NSNumber)?.intValue == 1000)
        #expect((payload["pixelHeight"] as? NSNumber)?.intValue == 500)
        #expect((payload["maxBytes"] as? NSNumber)?.intValue == MCPToolResultFormatting.maxEncodedBytes)
    }
}

func makeQuadrantImage(_ width: Int, _ height: Int) -> CGImage {
    makeTestImage(width: width, height: height, colors: [
        CGColor(red: 1, green: 0, blue: 0, alpha: 1),
        CGColor(red: 0, green: 1, blue: 0, alpha: 1),
        CGColor(red: 0, green: 0, blue: 1, alpha: 1),
        CGColor(red: 1, green: 1, blue: 0, alpha: 1)
    ])
}

func pixelColor(_ image: CGImage, columnX: Int, yFromTop: Int) -> [Int] {
    let width = image.width
    let height = image.height
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return [] }
    // CGImage row 0 in raw memory is bottom in default context? Draw and sample from bottom-left origin converted:
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let data = context.data else { return [] }
    let raw = data.assumingMemoryBound(to: UInt8.self)
    let yFromBottom = height - 1 - yFromTop
    let offset = yFromBottom * (width * 4) + columnX * 4
    return [Int(raw[offset]), Int(raw[offset + 1]), Int(raw[offset + 2])]
}
