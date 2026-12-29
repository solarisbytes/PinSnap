import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

enum RecordingResolutionCap: String, CaseIterable, Equatable, Sendable {
    case native
    case longEdge2560 = "2560"
    case longEdge1920 = "1920"

    var maxLongEdgePixels: Int? {
        switch self {
        case .native: nil
        case .longEdge2560: 2560
        case .longEdge1920: 1920
        }
    }
}

struct RecordingBudget: Equatable, Sendable {
    var maxDuration: TimeInterval
    var maxFileBytes: Int64
    var warningFraction: Double
    var minFreeDiskBytes: Int64

    static let `default` = RecordingBudget(
        maxDuration: 10 * 60,
        maxFileBytes: 2 * 1024 * 1024 * 1024,
        warningFraction: 0.8,
        minFreeDiskBytes: 500 * 1024 * 1024
    )
}

struct RecordingGeometry: Equatable, Sendable {
    let pixelCropRect: CGRect
    let sourceRect: CGRect
    let width: Int
    let height: Int
}

struct RecordScreenRequest: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let localSelectionRect: CGRect
    let globalSelectionRect: CGRect
    let screenPixelSize: CGSize
    let overlayWindowNumbers: [Int]
}

struct RecordingConfiguration: Equatable, Sendable {
    var fps: Int
    var resolutionCap: RecordingResolutionCap
    var showsCursor: Bool
    var budget: RecordingBudget

    static let capturesAudio = false
    static let queueDepth = 6

    init(
        fps: Int = 30,
        resolutionCap: RecordingResolutionCap = .native,
        showsCursor: Bool = true,
        budget: RecordingBudget = .default
    ) {
        self.fps = fps == 60 ? 60 : 30
        self.resolutionCap = resolutionCap
        self.showsCursor = showsCursor
        self.budget = budget
    }

    /// Maps a local AppKit (bottom-left origin) selection to integer pixel bounds, rounds even dimensions DOWN
    /// to >= 2 pixels, derives a matching display-local top-left sourceRect (no aspect stretch of sourceRect),
    /// and computes capped output dimensions (even, aspect-preserving within integer rounding).
    func makeGeometry(
        localSelectionRect: CGRect,
        screenSize: CGSize,
        pixelSize: CGSize
    ) -> RecordingGeometry? {
        guard screenSize.width > 0, screenSize.height > 0,
              pixelSize.width >= 2, pixelSize.height >= 2,
              localSelectionRect.standardized.width > 0, localSelectionRect.standardized.height > 0
        else { return nil }

        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localSelectionRect,
            screenSize: screenSize,
            imagePixelSize: pixelSize
        )
        let pixelBounds = CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height)
        let originX = Int(min(max(crop.minX, pixelBounds.minX), pixelBounds.maxX).rounded(.down))
        let originY = Int(min(max(crop.minY, pixelBounds.minY), pixelBounds.maxY).rounded(.down))
        let maxWidth = max(0, Int(pixelSize.width.rounded(.down)) - originX)
        let maxHeight = max(0, Int(pixelSize.height.rounded(.down)) - originY)
        let evenWidth = min(Int(crop.width.rounded(.down)), maxWidth) & ~1
        let evenHeight = min(Int(crop.height.rounded(.down)), maxHeight) & ~1
        guard evenWidth >= 2, evenHeight >= 2 else { return nil }

        let scaleX = pixelSize.width / screenSize.width
        let scaleY = pixelSize.height / screenSize.height
        guard scaleX > 0, scaleY > 0 else { return nil }
        let sourceRect = CGRect(
            x: CGFloat(originX) / scaleX,
            y: CGFloat(originY) / scaleY,
            width: CGFloat(evenWidth) / scaleX,
            height: CGFloat(evenHeight) / scaleY
        )

        var outputWidth = evenWidth
        var outputHeight = evenHeight
        if let cap = resolutionCap.maxLongEdgePixels, max(outputWidth, outputHeight) > cap {
            let ratio = Double(cap) / Double(max(outputWidth, outputHeight))
            outputWidth = Int((Double(outputWidth) * ratio).rounded(.down)) & ~1
            outputHeight = Int((Double(outputHeight) * ratio).rounded(.down)) & ~1
        }
        guard outputWidth >= 2, outputHeight >= 2 else { return nil }

        return RecordingGeometry(
            pixelCropRect: CGRect(
                x: CGFloat(originX),
                y: CGFloat(originY),
                width: CGFloat(evenWidth),
                height: CGFloat(evenHeight)
            ),
            sourceRect: sourceRect,
            width: outputWidth,
            height: outputHeight
        )
    }

    func makeStreamConfiguration(geometry: RecordingGeometry) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.width = geometry.width
        config.height = geometry.height
        config.sourceRect = geometry.sourceRect
        config.showsCursor = showsCursor
        config.capturesAudio = Self.capturesAudio
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = Self.queueDepth
        config.captureResolution = .best
        config.scalesToFit = true
        return config
    }
}
