import CoreGraphics
import Foundation

struct MCPToolWorkerDependencies: Sendable {
    let screenCapturer: any ScreenCapturing
    let ocrRecognizer: any OCRRecognizing
    let permissionProvider: any ScreenCapturePermissionProviding
    let snapshotProvider: any ScreenSnapshotProviding
    let sessionStateProvider: any ScreenSessionStateProviding
    let extraExclusionProvider: @MainActor @Sendable () -> [Int]
    let imageEncoder: @Sendable (CGImage, ImageExportFormat, Double) throws -> Data
    let imageResizer: @Sendable (CGImage, CGSize) -> CGImage?
}

enum MCPToolWorkerOutcome: Sendable {
    case result(Data)
    case cancelled
    case timedOut
}

enum MCPToolResultFormatting {
    static let maxEncodedBytes = 8 * 1024 * 1024
    static let maxOCRScalars = 200_000
    static let maxOCRUTF8Bytes = 1024 * 1024

    static func callToolResultData(
        content: [[String: Any]],
        structuredContent: [String: Any]? = nil,
        isError: Bool
    ) -> Data {
        var result: [String: Any] = [
            "content": content,
            "isError": NSNumber(value: isError)
        ]
        if let structuredContent, !isError {
            result["structuredContent"] = structuredContent
        }
        return (try? JSONSerialization.data(withJSONObject: result, options: [])) ?? Data("{}".utf8)
    }

    static func toolErrorData(
        code: String,
        message: String,
        context: [String: Any] = [:]
    ) -> Data {
        var payload: [String: Any] = ["code": code, "message": message]
        for (key, value) in context { payload[key] = value }
        let text = MCPJSONRPC.compactJSONString(payload)
        return callToolResultData(
            content: [["type": "text", "text": text]],
            isError: true
        )
    }

    static func truncateOCR(_ raw: String) -> (text: String, truncated: Bool) {
        var text = ""
        var scalarCount = 0
        var utf8Count = 0
        var truncated = false
        for scalar in raw.unicodeScalars {
            if scalarCount >= maxOCRScalars || utf8Count + scalar.utf8.count > maxOCRUTF8Bytes {
                truncated = true
                break
            }
            text.unicodeScalars.append(scalar)
            scalarCount += 1
            utf8Count += scalar.utf8.count
        }
        return (text, truncated)
    }
}
