import CoreGraphics
import Darwin
import Foundation
import OSLog

/// Coordinates one-shot background Vision OCR warmup per macOS build and OCR configuration signature so first-time
/// Apple Neural Engine E5RT model compilation completes off the interactive path without polluting unit tests.
@MainActor
final class OCRWarmupCoordinator {
    static let warmedSignatureDefaultsKey = "ocr.warmedSignature"

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "OCR"
    )
    private let ocrService: OCRRecognizing
    private let defaults: UserDefaults
    private let signatureProvider: () -> String
    private let warmupImageProvider: () -> CGImage?
    private var warmupTask: Task<Void, Never>?
    private var warmupGeneration: UInt64 = 0

    var isWarmingUp: Bool { warmupTask != nil }

    init(
        ocrService: OCRRecognizing,
        defaults: UserDefaults = .standard,
        signatureProvider: (() -> String)? = nil,
        warmupImageProvider: (() -> CGImage?)? = nil
    ) {
        self.ocrService = ocrService
        self.defaults = defaults
        self.signatureProvider = signatureProvider ?? Self.defaultSignature
        self.warmupImageProvider = warmupImageProvider ?? OCRService.makeWarmupImage
    }

    static func currentOSBuildIdentifier() -> String {
        var size = 0
        if sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 1 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 {
                let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                if let build = String(bytes: bytes, encoding: .utf8), !build.isEmpty {
                    return build
                }
            }
        }
        return ProcessInfo.processInfo.operatingSystemVersionString
    }

    static func defaultSignature() -> String {
        "\(currentOSBuildIdentifier())|\(OCRService.configurationSignature)"
    }

    var needsWarmup: Bool {
        defaults.string(forKey: Self.warmedSignatureDefaultsKey) != signatureProvider()
    }

    func scheduleWarmupIfNeeded(delay: Duration = .seconds(3)) {
        let targetSignature = signatureProvider()
        guard defaults.string(forKey: Self.warmedSignatureDefaultsKey) != targetSignature else { return }

        warmupGeneration &+= 1
        let generation = warmupGeneration
        warmupTask?.cancel()
        let ocrService = ocrService
        warmupTask = Task(priority: .utility) { [weak self] in
            defer {
                if let self, self.warmupGeneration == generation {
                    self.warmupTask = nil
                }
            }
            if delay > .zero {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
            }
            guard let self, !Task.isCancelled, warmupGeneration == generation,
                  defaults.string(forKey: Self.warmedSignatureDefaultsKey) != targetSignature,
                  let image = warmupImageProvider() else { return }
            do {
                let text = try await PerformanceSignpost.measureAsync("WarmUpOCR") {
                    try await ocrService.recognizeText(in: image, priority: .utility)
                }
                guard !Task.isCancelled, warmupGeneration == generation else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                defaults.set(targetSignature, forKey: Self.warmedSignatureDefaultsKey)
                logger.info("Completed background OCR warmup")
            } catch is CancellationError {
                return
            } catch {
                logger.debug("Background OCR warmup did not complete: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func cancelWarmup() {
        warmupGeneration &+= 1
        warmupTask?.cancel()
        warmupTask = nil
    }

    func markWarmedBySuccessfulOCR() {
        cancelWarmup()
        defaults.set(signatureProvider(), forKey: Self.warmedSignatureDefaultsKey)
    }
}
