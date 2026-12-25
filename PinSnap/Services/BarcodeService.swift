import CoreGraphics
import Foundation
import Vision

enum BarcodeError: Error, Equatable {
    case noBarcodeFound
    case detectionFailed(String)
}

/// Offline Vision QR/barcode decoding service: runs in the background and returns a deduplicated payload list.
final class BarcodeService: Sendable {
    /// Trims, filters empty strings, and deduplicates by first appearance to avoid duplicate copying or silent loss
    /// with multiple codes.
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

    /// Joins multiple payloads into pasteboard text.
    static func formatClipboardText(from payloads: [String]) -> String {
        mergePayloads(payloads).joined(separator: "\n")
    }

    /// Returns a single valid http/https URL (for explicit user confirmation to open; never opens the browser
    /// automatically in the background).
    static func webURL(from payloads: [String]) -> URL? {
        let unique = mergePayloads(payloads)
        guard unique.count == 1,
              let url = URL(string: unique[0]),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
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
            let payloads = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            return payloads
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

        let observations = OCRService.sortInReadingOrder(request.results ?? [], boundingBox: \.boundingBox)
        let payloads = mergePayloads(observations.compactMap(\.payloadStringValue))
        guard !payloads.isEmpty else {
            throw BarcodeError.noBarcodeFound
        }
        return payloads
    }
}
