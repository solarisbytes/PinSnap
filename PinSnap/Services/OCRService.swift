import CoreGraphics
import Foundation
import Vision

enum OCRError: Error {
    case noTextFound
    case recognitionFailed(String)
}

/// Offline Vision OCR service: runs in the background and validates the device-supported language list.
final class OCRService: Sendable {
    private static let preferredLanguages = ["zh-Hans", "zh-Hant", "en-US"]

    /// Filters target languages by the device-supported list to avoid failures from hardcoded unsupported languages.
    static func resolveLanguages(preferred: [String] = preferredLanguages, supported: [String]) -> [String] {
        let supportedSet = Set(supported)
        return preferred.filter { supportedSet.contains($0) }
    }

    /// Merges Vision observation text blocks.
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

    private struct ReadingOrderEntry {
        let index: Int
        let box: CGRect
    }

    /// Reading-order sort using a strict weak order plus line bucketing (Vision bottom-left origin: top to bottom, left
    /// to right within a line).
    /// Avoids non-transitive cycles from using pairwise Y tolerance directly in `Array.sorted(by:)`.
    static func sortInReadingOrder<T>(_ items: [T], boundingBox: (T) -> CGRect) -> [T] {
        let entries = items.enumerated().map { ReadingOrderEntry(index: $0.offset, box: boundingBox($0.element)) }
        let sortedByY = entries.sorted { lhs, rhs in
            if lhs.box.midY != rhs.box.midY { return lhs.box.midY > rhs.box.midY }
            if lhs.box.minX != rhs.box.minX { return lhs.box.minX < rhs.box.minX }
            if lhs.box.height != rhs.box.height { return lhs.box.height > rhs.box.height }
            return lhs.index < rhs.index
        }

        var lines: [[ReadingOrderEntry]] = []
        var anchorMidY: CGFloat = 0
        var anchorHeight: CGFloat = 0
        for entry in sortedByY {
            if lines.isEmpty {
                lines.append([entry])
                anchorMidY = entry.box.midY
                anchorHeight = entry.box.height
                continue
            }
            let tolerance = max(anchorHeight, entry.box.height) * 0.5
            if abs(entry.box.midY - anchorMidY) <= tolerance {
                lines[lines.count - 1].append(entry)
                anchorHeight = max(anchorHeight, entry.box.height)
            } else {
                lines.append([entry])
                anchorMidY = entry.box.midY
                anchorHeight = entry.box.height
            }
        }

        return lines.flatMap { line in
            line.sorted { lhs, rhs in
                if lhs.box.minX != rhs.box.minX { return lhs.box.minX < rhs.box.minX }
                if lhs.box.midY != rhs.box.midY { return lhs.box.midY > rhs.box.midY }
                return lhs.index < rhs.index
            }.map { items[$0.index] }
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

        // Sort in reading order: strict weak total order plus line bucketing, left to right within a line.
        let observations = sortInReadingOrder(request.results ?? [], boundingBox: \.boundingBox)
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        let merged = mergeRecognizedLines(lines)
        guard !merged.isEmpty else {
            throw OCRError.noTextFound
        }
        return merged
    }
}
