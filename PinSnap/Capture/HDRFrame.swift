import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Dual-image capture payload: verified HDR source (optional), its independent 8-bit sRGB companion, and the
/// validated source headroom shared by tone mapping and HDR passthrough crops.
struct CapturedFrame: Sendable {
    let hdrImage: CGImage?
    let sdrImage: CGImage
    let sourceHeadroom: Float
    let sourceColorSpaceSummary: String

    init(
        hdrImage: CGImage?,
        sdrImage: CGImage,
        sourceHeadroom: Float,
        sourceColorSpaceSummary: String = ""
    ) {
        self.hdrImage = hdrImage
        self.sdrImage = sdrImage
        self.sourceHeadroom = sourceHeadroom
        self.sourceColorSpaceSummary = sourceColorSpaceSummary
    }

    static func sdrOnly(_ image: CGImage) -> CapturedFrame {
        CapturedFrame(hdrImage: nil, sdrImage: image, sourceHeadroom: 1, sourceColorSpaceSummary: "sdr")
    }
}

/// Pure runtime/preference gate for HDR capture. Evaluated on every capture so a persisted true value cannot bypass
/// an OS downgrade or Intel hardware.
struct HDRCaptureEligibility: Equatable, Sendable {
    let osMajorVersion: Int
    let isAppleSilicon: Bool
    let hdrCaptureEnabled: Bool

    var isEligible: Bool {
        Self.isEligible(
            osMajorVersion: osMajorVersion,
            isAppleSilicon: isAppleSilicon,
            hdrCaptureEnabled: hdrCaptureEnabled
        )
    }

    static func isEligible(
        osMajorVersion: Int,
        isAppleSilicon: Bool,
        hdrCaptureEnabled: Bool
    ) -> Bool {
        osMajorVersion >= 15 && isAppleSilicon && hdrCaptureEnabled
    }

    static func isSystemSupported(osMajorVersion: Int, isAppleSilicon: Bool) -> Bool {
        osMajorVersion >= 15 && isAppleSilicon
    }

    static var currentOSMajorVersion: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }

    static var currentIsAppleSilicon: Bool {
        #if arch(arm64)
            true
        #else
            false
        #endif
    }
}

enum HDRStreamPreset: String, Equatable, Sendable {
    case localDisplay
    case canonicalDisplay
}

/// Pure value representation of preset intent plus explicit overrides so tests can verify assembly on macOS 14
/// without instantiating or invoking `SCScreenshotManager`.
struct HDRStreamConfigurationValues: Equatable, Sendable {
    let preset: HDRStreamPreset
    let showsCursor: Bool
    let captureResolutionBest: Bool
    let sourceRect: CGRect
    let width: Int
    let height: Int
    let scalesToFit: Bool

    static func make(
        preset: HDRStreamPreset = .localDisplay,
        sourceRect: CGRect = .zero,
        width: Int,
        height: Int
    ) -> HDRStreamConfigurationValues {
        HDRStreamConfigurationValues(
            preset: preset,
            showsCursor: false,
            captureResolutionBest: true,
            sourceRect: sourceRect,
            width: max(1, width),
            height: max(1, height),
            scalesToFit: true
        )
    }

    @available(macOS 15.0, *)
    func makeStreamConfiguration() -> SCStreamConfiguration {
        let presetValue: SCStreamConfiguration.Preset = switch preset {
        case .localDisplay: .captureHDRScreenshotLocalDisplay
        case .canonicalDisplay: .captureHDRScreenshotCanonicalDisplay
        }
        let configuration = SCStreamConfiguration(preset: presetValue)
        // Keep preset pixelFormat, colorSpaceName, and captureDynamicRange untouched; never read colorSpaceName here.
        configuration.showsCursor = showsCursor
        configuration.captureResolution = .best
        configuration.sourceRect = sourceRect
        configuration.width = width
        configuration.height = height
        configuration.scalesToFit = scalesToFit
        return configuration
    }
}
