import CoreGraphics
import CoreText
import Foundation
import os
import Vision

enum OCRError: Error, Equatable {
    case noTextFound
    case recognitionFailed(String)
}

protocol OCRRecognizing: Sendable {
    func recognizeText(in image: CGImage, priority: TaskPriority) async throws -> String
}

extension OCRRecognizing {
    func recognizeText(in image: CGImage) async throws -> String {
        try await recognizeText(in: image, priority: .userInitiated)
    }
}

/// Thread-safe cache for resolved Vision recognition languages; never caches empty or failed lookups so transient
/// Vision errors cannot permanently disable CJK recognition.
final class OCRLanguageCache: Sendable {
    private let cachedLanguages = OSAllocatedUnfairLock<[String]?>(initialState: nil)

    func resolve(
        preferred: [String] = OCRService.preferredLanguages,
        supportedProvider: () -> [String]?
    ) -> [String] {
        if let cached = cachedLanguages.withLock({ $0 }) {
            return cached
        }
        guard let supported = supportedProvider() else { return [] }
        let resolved = OCRService.resolveLanguages(preferred: preferred, supported: supported)
        if !resolved.isEmpty {
            cachedLanguages.withLock { current in
                if current == nil {
                    current = resolved
                }
            }
        }
        return resolved
    }
}

/// Per-request cancellation bridge that invokes `VNRecognizeTextRequest.cancel()` outside the unfair lock.
final class OCRCancellationBox: Sendable {
    typealias RequestCanceller = @Sendable (VNRecognizeTextRequest) -> Void

    private struct State {
        var isCancelled = false
        var request: VNRecognizeTextRequest?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let requestCanceller: RequestCanceller

    init(requestCanceller: @escaping RequestCanceller = { $0.cancel() }) {
        self.requestCanceller = requestCanceller
    }

    var isCancelled: Bool {
        state.withLockUnchecked(\.isCancelled)
    }

    func register(_ request: VNRecognizeTextRequest) throws {
        let alreadyCancelled = state.withLockUnchecked { current -> Bool in
            if current.isCancelled {
                return true
            }
            current.request = request
            return false
        }
        if alreadyCancelled {
            throw CancellationError()
        }
    }

    func clear() {
        state.withLockUnchecked { current in
            current.request = nil
        }
    }

    func cancel() {
        let activeRequest = state.withLockUnchecked { current -> VNRecognizeTextRequest? in
            current.isCancelled = true
            let request = current.request
            current.request = nil
            return request
        }
        if let activeRequest {
            requestCanceller(activeRequest)
        }
    }
}

/// Offline Vision OCR service: runs in the background and validates the device-supported language list.
final class OCRService: OCRRecognizing, Sendable {
    static let preferredLanguages = ["zh-Hans", "zh-Hant", "en-US"]
    static let configurationSignature = "accurate|lc:1|\(preferredLanguages.joined(separator: ","))"
    private static let sharedLanguageCache = OCRLanguageCache()
    /// ASCII-safe Unicode escapes for "A<CJK-Simplified><CJK-Traditional>" so repo CJK checks pass while exercising
    /// Latin + Simplified + Traditional recognition pipelines during warmup.
    private static let warmupSampleText = "A\u{4E2D}\u{7E41}"

    typealias RequestPerformer = @Sendable (CGImage, VNRecognizeTextRequest) throws -> Void

    private let languageCache: OCRLanguageCache
    private let supportedLanguagesProvider: @Sendable () -> [String]?
    private let requestPerformer: RequestPerformer
    private let requestCanceller: OCRCancellationBox.RequestCanceller

    init(
        languageCache: OCRLanguageCache = OCRService.sharedLanguageCache,
        supportedLanguagesProvider: (@Sendable () -> [String]?)? = nil,
        requestPerformer: RequestPerformer? = nil,
        requestCanceller: OCRCancellationBox.RequestCanceller? = nil
    ) {
        self.languageCache = languageCache
        self.supportedLanguagesProvider = supportedLanguagesProvider ?? Self.defaultSupportedLanguages
        self.requestPerformer = requestPerformer ?? Self.defaultPerformRequest
        self.requestCanceller = requestCanceller ?? { $0.cancel() }
    }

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

    /// Builds a small high-contrast sample image containing Latin, Simplified, and Traditional CJK glyphs so warmup
    /// exercises detection, recognition, and language correction stages end to end.
    static func makeWarmupImage() -> CGImage? {
        let width = 256
        let height = 64
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 34, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        ]
        guard let attributed = CFAttributedStringCreate(
            kCFAllocatorDefault,
            warmupSampleText as CFString,
            attributes as CFDictionary
        ) else {
            return nil
        }
        let line = CTLineCreateWithAttributedString(attributed)
        context.textPosition = CGPoint(x: 24, y: 18)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    func recognizeText(in image: CGImage, priority: TaskPriority = .userInitiated) async throws -> String {
        try Task.checkCancellation()
        return try await PerformanceSignpost.measureAsync("RecognizeText") {
            try Task.checkCancellation()
            let cancellationBox = OCRCancellationBox(requestCanceller: requestCanceller)
            let languageCache = self.languageCache
            let supportedLanguagesProvider = self.supportedLanguagesProvider
            let requestPerformer = self.requestPerformer
            let worker = Task.detached(priority: priority) {
                try Self.performRecognition(
                    in: image,
                    cancellationBox: cancellationBox,
                    languageCache: languageCache,
                    supportedLanguagesProvider: supportedLanguagesProvider,
                    requestPerformer: requestPerformer
                )
            }
            let text = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                cancellationBox.cancel()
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

    private static func defaultSupportedLanguages() -> [String]? {
        let probe = VNRecognizeTextRequest()
        probe.recognitionLevel = .accurate
        return try? probe.supportedRecognitionLanguages()
    }

    private static func defaultPerformRequest(image: CGImage, request: VNRecognizeTextRequest) throws {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
    }

    private static func performRecognition(
        in image: CGImage,
        cancellationBox: OCRCancellationBox,
        languageCache: OCRLanguageCache,
        supportedLanguagesProvider: () -> [String]?,
        requestPerformer: RequestPerformer
    ) throws -> String {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let resolved = languageCache.resolve(supportedProvider: supportedLanguagesProvider)
        if !resolved.isEmpty {
            request.recognitionLanguages = resolved
        }

        try cancellationBox.register(request)
        defer { cancellationBox.clear() }
        try Task.checkCancellation()

        do {
            try requestPerformer(image, request)
        } catch {
            if cancellationBox.isCancelled {
                throw CancellationError()
            }
            try Task.checkCancellation()
            let nsError = error as NSError
            if nsError.domain == VNErrorDomain, nsError.code == VNErrorCode.requestCancelled.rawValue {
                throw CancellationError()
            }
            throw OCRError.recognitionFailed(error.localizedDescription)
        }
        if cancellationBox.isCancelled {
            throw CancellationError()
        }
        try Task.checkCancellation()

        let observations = sortInReadingOrder(request.results ?? [], boundingBox: \.boundingBox)
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        let merged = mergeRecognizedLines(lines)
        guard !merged.isEmpty else {
            throw OCRError.noTextFound
        }
        return merged
    }
}
