import CoreGraphics
import Foundation

struct GIFExportTimeRange: Equatable, Sendable {
    let start: TimeInterval
    let end: TimeInterval

    var duration: TimeInterval { end - start }
}

struct GIFExportOptions: Equatable, Sendable {
    static let maximumDuration: TimeInterval = 15
    static let defaultFramesPerSecond: Double = 10
    static let defaultMaximumWidth = 960
    static let maximumPixelCount = 960 * 540
    static let maximumSourcePixelCount: Double = 50_000_000
    static let minimumMaximumWidth = 160
    static let supportedFrameRates: [Double] = [defaultFramesPerSecond]

    var framesPerSecond: Double = defaultFramesPerSecond
    var maximumWidth: Int = defaultMaximumWidth
    var startTime: TimeInterval = 0
    var duration: TimeInterval?

    func timeRange(sourceDuration: TimeInterval) throws -> GIFExportTimeRange {
        guard sourceDuration.isFinite, sourceDuration > 0 else {
            throw GIFExportError.invalidSourceDuration
        }
        guard Self.supportedFrameRates.contains(framesPerSecond),
              maximumWidth >= Self.minimumMaximumWidth,
              maximumWidth <= Self.defaultMaximumWidth
        else {
            throw GIFExportError.unsupportedOptions
        }
        guard startTime.isFinite, startTime >= 0, startTime < sourceDuration else {
            throw GIFExportError.invalidTimeRange
        }

        let requestedDuration = duration ?? (sourceDuration - startTime)
        guard requestedDuration.isFinite, requestedDuration > 0 else {
            throw GIFExportError.invalidTimeRange
        }
        guard requestedDuration <= Self.maximumDuration else {
            throw GIFExportError.durationExceedsLimit
        }
        guard startTime + requestedDuration <= sourceDuration + 0.000_001 else {
            throw GIFExportError.invalidTimeRange
        }
        let end = min(sourceDuration, startTime + requestedDuration)
        guard end - startTime > 0 else { throw GIFExportError.invalidTimeRange }
        return GIFExportTimeRange(start: startTime, end: end)
    }

    func validateSourceRenderSize(_ size: CGSize) throws {
        let pixels = size.width * size.height
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              pixels.isFinite, pixels <= Self.maximumSourcePixelCount
        else {
            throw GIFExportError.sourceTooLarge
        }
    }

    func targetPixelSize(sourceWidth: Int, sourceHeight: Int) throws -> CGSize {
        guard sourceWidth > 0, sourceHeight > 0 else { throw GIFExportError.invalidSourceDuration }
        let width = Double(sourceWidth)
        let height = Double(sourceHeight)
        let widthScale = Double(maximumWidth) / width
        let pixelScale = (Double(Self.maximumPixelCount) / (width * height)).squareRoot()
        let scale = min(1, widthScale, pixelScale)
        let targetWidth = min(maximumWidth, max(1, Int((width * scale).rounded(.down))))
        let rawHeight = max(1, Int((height * scale).rounded(.down)))
        let targetHeight = max(1, min(rawHeight, Self.maximumPixelCount / targetWidth))
        return CGSize(width: targetWidth, height: targetHeight)
    }
}

struct GIFSamplingCursor: Equatable, Sendable {
    private let startTime: TimeInterval
    private let endTime: TimeInterval
    private let interval: TimeInterval
    private let tolerance = 0.000_001
    private var nextThreshold: TimeInterval
    private var hasSelectedFrame = false

    init(startTime: TimeInterval, endTime: TimeInterval, framesPerSecond: Double) {
        self.startTime = startTime
        self.endTime = endTime
        interval = 1 / framesPerSecond
        nextThreshold = startTime + interval
    }

    mutating func shouldSelect(timestamp: TimeInterval) -> Bool {
        guard timestamp.isFinite,
              timestamp >= startTime - tolerance,
              timestamp < endTime else { return false }
        if !hasSelectedFrame {
            hasSelectedFrame = true
            return true
        }
        guard timestamp + tolerance >= nextThreshold else { return false }
        repeat {
            nextThreshold += interval
        } while nextThreshold <= timestamp + tolerance
        return true
    }

    static func frameDelay(currentTimestamp: TimeInterval, nextTimestamp: TimeInterval) -> TimeInterval {
        max(0.02, nextTimestamp - currentTimestamp)
    }
}

enum GIFExportIntervalInput {
    static func parse(
        startText: String,
        durationText: String,
        sourceDuration: TimeInterval
    ) throws -> GIFExportOptions {
        guard let start = parseNumber(startText),
              let duration = parseNumber(durationText)
        else {
            throw GIFExportError.invalidTimeRange
        }
        let options = GIFExportOptions(startTime: start, duration: duration)
        _ = try options.timeRange(sourceDuration: sourceDuration)
        return options
    }

    private static func parseNumber(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

enum GIFExportError: LocalizedError, Equatable {
    case noVideoTrack
    case invalidSourceDuration
    case invalidTimeRange
    case durationExceedsLimit
    case unsupportedOptions
    case insufficientDiskSpace
    case sourceAccessDenied
    case sourceTooLarge
    case invalidDestination
    case destinationCreationFailed
    case readerStartFailed
    case frameRenderFailed
    case finalizeFailed
    case noFramesEncoded

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            L10n.tr("gif.error.noVideoTrack")
        case .invalidSourceDuration, .invalidTimeRange:
            L10n.tr("gif.error.invalidRange")
        case .durationExceedsLimit:
            L10n.format("gif.error.durationLimit", Int(GIFExportOptions.maximumDuration))
        case .unsupportedOptions:
            L10n.tr("gif.error.unsupportedOptions")
        case .insufficientDiskSpace:
            L10n.tr("gif.error.diskSpace")
        case .sourceAccessDenied:
            L10n.tr("gif.error.sourceAccess")
        case .sourceTooLarge:
            L10n.tr("gif.error.sourceTooLarge")
        case .invalidDestination:
            L10n.tr("gif.error.invalidDestination")
        case .destinationCreationFailed:
            L10n.tr("gif.error.destination")
        case .readerStartFailed:
            L10n.tr("gif.error.reader")
        case .frameRenderFailed:
            L10n.tr("gif.error.frame")
        case .finalizeFailed:
            L10n.tr("gif.error.finalize")
        case .noFramesEncoded:
            L10n.tr("gif.error.noFrames")
        }
    }
}
