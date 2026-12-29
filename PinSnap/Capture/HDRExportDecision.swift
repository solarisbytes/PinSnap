import CoreGraphics
import Foundation

enum HDRCaptureMode: Equatable, Sendable {
    case sdrOnly
    case hdrRequested
}

enum HDRExportDestination: Equatable, Sendable {
    case savePanel
    case quickSave
    case autoSave
    case inlineCopy
    case fileCopy
    case pin
    case ocr
    case barcode
}

enum DowngradeReason: String, Equatable, Sendable, CaseIterable {
    case hdrDisabledOrUnavailable
    case annotationsPresent
    case nonDefaultExportStyle
    case contentZoomed
    case replayBakedBase
    case crossTileSelection
    case formatDoesNotSupportHDR
    case pinCanonicalSDR
    case sdrOnlyDestination
}

enum ExportRepresentation: Equatable, Sendable {
    case hdrPassthrough(format: ImageExportFormat)
    case sdrRendered(format: ImageExportFormat, reason: DowngradeReason)
}

/// Pure format/qualification decision model. Initial format selection is kept separate from per-format resolution
/// so SavePanel format changes and silent saves share identical rules.
enum HDRExportDecision {
    static func initialSaveFormat(
        defaultFormat: ImageExportFormat,
        preferHDRHEIC: Bool,
        hdrPassthroughEligible: Bool
    ) -> ImageExportFormat {
        if preferHDRHEIC, hdrPassthroughEligible {
            return .heic
        }
        return defaultFormat
    }

    // swiftlint:disable:next function_parameter_count
    static func resolveRepresentation(
        mode: HDRCaptureMode,
        hdrAvailable: Bool,
        hasAnnotations: Bool,
        isExportStyleDefault: Bool,
        isContentZoomed: Bool,
        isReplayBakedBase: Bool,
        selectionCrossesStitchedTiles: Bool,
        destination: HDRExportDestination,
        targetFormat: ImageExportFormat?
    ) -> ExportRepresentation {
        if destination == .ocr || destination == .barcode {
            return .sdrRendered(format: .png, reason: .sdrOnlyDestination)
        }
        let sdrFormat = targetFormat ?? .png
        guard mode == .hdrRequested, hdrAvailable else {
            return .sdrRendered(format: sdrFormat, reason: .hdrDisabledOrUnavailable)
        }
        let flags = CropEditFlags(
            annotations: hasAnnotations,
            styleDefault: isExportStyleDefault,
            zoomed: isContentZoomed,
            replay: isReplayBakedBase,
            crossTile: selectionCrossesStitchedTiles
        )
        if let reason = cropOrEditReason(flags) {
            return .sdrRendered(format: sdrFormat, reason: reason)
        }
        return formatQualifiedRepresentation(destination: destination, targetFormat: targetFormat, sdrFormat: sdrFormat)
    }

    private struct CropEditFlags {
        let annotations: Bool
        let styleDefault: Bool
        let zoomed: Bool
        let replay: Bool
        let crossTile: Bool
    }

    private static func cropOrEditReason(_ flags: CropEditFlags) -> DowngradeReason? {
        if flags.annotations { return .annotationsPresent }
        if !flags.styleDefault { return .nonDefaultExportStyle }
        if flags.zoomed { return .contentZoomed }
        if flags.replay { return .replayBakedBase }
        if flags.crossTile { return .crossTileSelection }
        return nil
    }

    private static func formatQualifiedRepresentation(
        destination: HDRExportDestination,
        targetFormat: ImageExportFormat?,
        sdrFormat: ImageExportFormat
    ) -> ExportRepresentation {
        if destination == .pin {
            return .sdrRendered(format: sdrFormat, reason: .pinCanonicalSDR)
        }
        if destination == .inlineCopy || destination == .fileCopy {
            return .hdrPassthrough(format: .heic)
        }
        guard targetFormat == .heic else {
            return .sdrRendered(format: sdrFormat, reason: .formatDoesNotSupportHDR)
        }
        return .hdrPassthrough(format: .heic)
    }

    /// Checks single-tile containment of a global AppKit selection rect (within tolerance) and returns the clamped
    /// integer pixel crop rect inside that tile's image. Returns nil if the selection crosses tiles or escapes
    /// pixel bounds.
    static func singleTilePixelCrop(
        globalSelectionRect: CGRect,
        tileFrame: CGRect,
        imagePixelSize: CGSize,
        containmentTolerance: CGFloat = 1e-4
    ) -> CGRect? {
        let std = globalSelectionRect.standardized
        guard std.width > 0, std.height > 0, tileFrame.width > 0, tileFrame.height > 0,
              imagePixelSize.width > 0, imagePixelSize.height > 0
        else { return nil }
        let tol = max(0, containmentTolerance)
        guard std.minX >= tileFrame.minX - tol,
              std.maxX <= tileFrame.maxX + tol,
              std.minY >= tileFrame.minY - tol,
              std.maxY <= tileFrame.maxY + tol
        else { return nil }
        let localRect = CoordinateConverter.localAppKitRect(fromGlobal: std, screenFrame: tileFrame)
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localRect,
            screenSize: tileFrame.size,
            imagePixelSize: imagePixelSize
        )
        guard pixelRect.width >= 1, pixelRect.height >= 1,
              pixelRect.minX >= 0, pixelRect.minY >= 0,
              pixelRect.maxX <= imagePixelSize.width,
              pixelRect.maxY <= imagePixelSize.height
        else { return nil }
        return pixelRect
    }
}

struct RenderedExportImage: Sendable {
    let image: CGImage
    let format: ImageExportFormat
    let isHDRPassthrough: Bool
}

/// Immutable Sendable snapshot captured on MainActor before SavePanel opens (or before background copy/export work).
/// Holds an SDR crop with exact existing render semantics plus an uncropped HDR source reference so 16F crops are
/// deferred until the final format is known.
struct CaptureExportSourceSnapshot: Sendable {
    let sdrImage: CGImage
    let hdrImage: CGImage?
    let hdrPixelRect: CGRect
    let sourceHeadroom: Float
    let hdrAvailableForDecision: Bool
    let mode: HDRCaptureMode
    let hasAnnotations: Bool
    let isExportStyleDefault: Bool
    let isContentZoomed: Bool
    let isReplayBakedBase: Bool
    let selectionCrossesStitchedTiles: Bool
    let preferHDRHEIC: Bool

    func representation(
        destination: HDRExportDestination,
        targetFormat: ImageExportFormat?
    ) -> ExportRepresentation {
        HDRExportDecision.resolveRepresentation(
            mode: mode,
            hdrAvailable: hdrAvailableForDecision,
            hasAnnotations: hasAnnotations,
            isExportStyleDefault: isExportStyleDefault,
            isContentZoomed: isContentZoomed,
            isReplayBakedBase: isReplayBakedBase,
            selectionCrossesStitchedTiles: selectionCrossesStitchedTiles,
            destination: destination,
            targetFormat: targetFormat
        )
    }

    var hdrPassthroughEligible: Bool {
        if case .hdrPassthrough = representation(destination: .quickSave, targetFormat: .heic) {
            return true
        }
        return false
    }

    func initialSaveFormat(defaultFormat: ImageExportFormat) -> ImageExportFormat {
        HDRExportDecision.initialSaveFormat(
            defaultFormat: defaultFormat,
            preferHDRHEIC: preferHDRHEIC,
            hdrPassthroughEligible: hdrPassthroughEligible
        )
    }

    /// Renders HDR passthrough (independent 16F crop + headroom re-tag) or returns the tone-mapped SDR crop for the
    /// resolved target format. Never passes raw HDR into an SDR render/encode path.
    func render(
        destination: HDRExportDestination,
        targetFormat: ImageExportFormat
    ) throws -> RenderedExportImage {
        try Task.checkCancellation()
        let resolved = representation(destination: destination, targetFormat: targetFormat)
        switch resolved {
        case let .hdrPassthrough(format):
            guard let hdrImage,
                  let cropped = HDRFrameProcessor.cropHDRImage(
                      hdrImage,
                      pixelRect: hdrPixelRect,
                      sourceHeadroom: sourceHeadroom
                  )
            else {
                throw HDRFrameError.cropFailed
            }
            try Task.checkCancellation()
            return RenderedExportImage(image: cropped, format: format, isHDRPassthrough: true)
        case let .sdrRendered(format, _):
            return RenderedExportImage(image: sdrImage, format: format, isHDRPassthrough: false)
        }
    }
}
