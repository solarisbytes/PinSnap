import CoreGraphics
import Foundation
import Vision

enum OCRError: Error {
    case noTextFound
    case recognitionFailed(String)
}

/// 离线 Vision OCR 服务：在后台执行并校验设备支持的语言列表。
final class OCRService: Sendable {
    private static let preferredLanguages = ["zh-Hans", "zh-Hant", "en-US"]

    /// 按设备支持列表过滤目标语言，避免硬编码不支持的语言导致失败。
    static func resolveLanguages(preferred: [String] = preferredLanguages, supported: [String]) -> [String] {
        let supportedSet = Set(supported)
        return preferred.filter { supportedSet.contains($0) }
    }

    /// 合并 Vision 观察结果文本块。
    static func mergeRecognizedLines(_ lines: [String]) -> String {
        lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    func recognizeText(in image: CGImage) async throws -> String {
        try await PerformanceSignpost.measureAsync("RecognizeText") {
            let worker = Task.detached(priority: .userInitiated) {
                try Self.performRecognition(in: image)
            }
            let text = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            return text
        }
    }

    private static func performRecognition(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        if let supported = try? request.supportedRecognitionLanguages() {
            let resolved = resolveLanguages(supported: supported)
            if !resolved.isEmpty {
                request.recognitionLanguages = resolved
            }
        }

        try Task.checkCancellation()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw OCRError.recognitionFailed(error.localizedDescription)
        }
        try Task.checkCancellation()

        // 按阅读顺序排序：从上到下（midY 降序，允许同行容差），同行从左到右（minX 升序）。
        let observations = (request.results ?? []).sorted { lhs, rhs in
            let lineTolerance = max(lhs.boundingBox.height, rhs.boundingBox.height) * 0.5
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > lineTolerance {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        let merged = mergeRecognizedLines(lines)
        guard !merged.isEmpty else {
            throw OCRError.noTextFound
        }
        return merged
    }
}
