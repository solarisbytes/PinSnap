import CoreGraphics
import Foundation
import Vision

enum BarcodeError: Error, Equatable {
    case noBarcodeFound
    case detectionFailed(String)
}

/// 离线 Vision 二维码 / 条形码解码服务：在后台执行并返回去重后的载荷列表。
final class BarcodeService: Sendable {
    /// 清理、过滤空串并按首次出现顺序去重，避免多码场景重复复制或静默丢失。
    static func mergePayloads(_ payloads: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in payloads {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    /// 合并多个载荷为剪贴板文本。
    static func formatClipboardText(from payloads: [String]) -> String {
        mergePayloads(payloads).joined(separator: "\n")
    }

    /// 返回单个合法的 http/https URL（供用户显式确认打开，绝不自动在后台打开浏览器）。
    static func webURL(from payloads: [String]) -> URL? {
        let unique = mergePayloads(payloads)
        guard unique.count == 1,
              let url = URL(string: unique[0]),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else {
            return nil
        }
        return url
    }

    func detectBarcodes(in image: CGImage) async throws -> [String] {
        try await PerformanceSignpost.measureAsync("DetectBarcodes") {
            let worker = Task.detached(priority: .userInitiated) {
                try Self.performDetection(in: image)
            }
            return try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
        }
    }

    private static func performDetection(in image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        try Task.checkCancellation()

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw BarcodeError.detectionFailed(error.localizedDescription)
        }
        try Task.checkCancellation()

        let observations = (request.results ?? []).sorted { lhs, rhs in
            let lineTolerance = max(lhs.boundingBox.height, rhs.boundingBox.height) * 0.5
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > lineTolerance {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        let payloads = mergePayloads(observations.compactMap(\.payloadStringValue))
        guard !payloads.isEmpty else {
            throw BarcodeError.noBarcodeFound
        }
        return payloads
    }
}
