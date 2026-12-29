import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct HDRDecisionAndConfigTests {
    private struct GateFlags {
        var mode: HDRCaptureMode = .hdrRequested
        var hdrAvailable = true
        var annotations = false
        var styleDefault = true
        var zoomed = false
        var replay = false
        var crossTile = false
    }

    private func resolve(
        gates: GateFlags = GateFlags(),
        destination: HDRExportDestination = .savePanel,
        targetFormat: ImageExportFormat? = .heic
    ) -> ExportRepresentation {
        HDRExportDecision.resolveRepresentation(
            mode: gates.mode,
            hdrAvailable: gates.hdrAvailable,
            hasAnnotations: gates.annotations,
            isExportStyleDefault: gates.styleDefault,
            isContentZoomed: gates.zoomed,
            isReplayBakedBase: gates.replay,
            selectionCrossesStitchedTiles: gates.crossTile,
            destination: destination,
            targetFormat: targetFormat
        )
    }

    @Test("HDR capture eligibility gates OS >= 15, Apple Silicon, and opt-in toggle")
    func eligibilityMatrix() {
        #expect(!HDRCaptureEligibility(osMajorVersion: 14, isAppleSilicon: true, hdrCaptureEnabled: true).isEligible)
        #expect(!HDRCaptureEligibility(osMajorVersion: 15, isAppleSilicon: false, hdrCaptureEnabled: true).isEligible)
        #expect(!HDRCaptureEligibility(osMajorVersion: 26, isAppleSilicon: true, hdrCaptureEnabled: false).isEligible)
        #expect(HDRCaptureEligibility(osMajorVersion: 15, isAppleSilicon: true, hdrCaptureEnabled: true).isEligible)
        #expect(HDRCaptureEligibility(osMajorVersion: 16, isAppleSilicon: true, hdrCaptureEnabled: true).isEligible)
        #expect(!HDRCaptureEligibility.isSystemSupported(osMajorVersion: 14, isAppleSilicon: true))
        #expect(!HDRCaptureEligibility.isSystemSupported(osMajorVersion: 15, isAppleSilicon: false))
        #expect(HDRCaptureEligibility.isSystemSupported(osMajorVersion: 15, isAppleSilicon: true))
    }

    @Test("Pure HDR stream configuration builder applies explicit overrides to both presets")
    func configurationBuilderOverrides() {
        let rect = CGRect(x: 12.5, y: 30, width: 640.25, height: 480)
        for preset in [HDRStreamPreset.localDisplay, .canonicalDisplay] {
            let values = HDRStreamConfigurationValues.make(preset: preset, sourceRect: rect, width: 1280, height: 960)
            #expect(values.preset == preset)
            #expect(!values.showsCursor)
            #expect(values.captureResolutionBest)
            #expect(values.sourceRect == rect)
            #expect(values.width == 1280)
            #expect(values.height == 960)
            #expect(values.scalesToFit)
            if #available(macOS 15.0, *) {
                let config = values.makeStreamConfiguration()
                #expect(!config.showsCursor)
                #expect(config.captureResolution == .best)
                #expect(config.sourceRect == rect)
                #expect(config.width == 1280)
                #expect(config.height == 960)
                #expect(config.scalesToFit)
                #expect(config.pixelFormat == 0x5247_6841) // 'RGhA' preset format kept
                #expect(config
                    .captureDynamicRange == (preset == .localDisplay ? .hdrLocalDisplay : .hdrCanonicalDisplay))
            }
        }
        let clamped = HDRStreamConfigurationValues.make(width: 0, height: -4)
        #expect(clamped.width == 1)
        #expect(clamped.height == 1)
    }

    @Test("initialSaveFormat respects preferHDRHEIC and eligibility gates")
    func initialSaveFormatMatrix() {
        #expect(HDRExportDecision.initialSaveFormat(
            defaultFormat: .png,
            preferHDRHEIC: true,
            hdrPassthroughEligible: true
        ) == .heic)
        #expect(HDRExportDecision.initialSaveFormat(
            defaultFormat: .png,
            preferHDRHEIC: false,
            hdrPassthroughEligible: true
        ) == .png)
        #expect(HDRExportDecision.initialSaveFormat(
            defaultFormat: .heic,
            preferHDRHEIC: false,
            hdrPassthroughEligible: true
        ) == .heic)
        #expect(HDRExportDecision.initialSaveFormat(
            defaultFormat: .jpeg,
            preferHDRHEIC: true,
            hdrPassthroughEligible: false
        ) == .jpeg)
        #expect(HDRExportDecision.initialSaveFormat(
            defaultFormat: .png,
            preferHDRHEIC: true,
            hdrPassthroughEligible: false
        ) == .png)
    }

    @Test("HDR passthrough succeeds only for HEIC save and copy destinations when all gates pass")
    func eligiblePassthroughMatrix() {
        #expect(resolve() == .hdrPassthrough(format: .heic))
        #expect(resolve(destination: .quickSave, targetFormat: .heic) == .hdrPassthrough(format: .heic))
        #expect(resolve(destination: .autoSave, targetFormat: .heic) == .hdrPassthrough(format: .heic))
        #expect(resolve(destination: .inlineCopy, targetFormat: nil) == .hdrPassthrough(format: .heic))
        #expect(resolve(destination: .fileCopy, targetFormat: nil) == .hdrPassthrough(format: .heic))
    }

    @Test("PNG, JPEG, and WebP targets always resolve to SDR formatDoesNotSupportHDR")
    func nonHEICFormatsDowngrade() {
        for format in [ImageExportFormat.png, .jpeg, .webp] {
            let expected = ExportRepresentation.sdrRendered(format: format, reason: .formatDoesNotSupportHDR)
            #expect(resolve(destination: .savePanel, targetFormat: format) == expected)
            #expect(resolve(destination: .quickSave, targetFormat: format) == expected)
            #expect(resolve(destination: .autoSave, targetFormat: format) == expected)
        }
    }

    @Test("Downgrade reason precedence is deterministic across competing crop and edit states")
    func reasonPrecedence() {
        #expect(resolve(gates: GateFlags(mode: .sdrOnly, hdrAvailable: false)) == .sdrRendered(
            format: .heic,
            reason: .hdrDisabledOrUnavailable
        ))
        var gates = GateFlags(
            hdrAvailable: false,
            annotations: true,
            styleDefault: false,
            zoomed: true,
            replay: true,
            crossTile: true
        )
        #expect(resolve(gates: gates) == .sdrRendered(format: .heic, reason: .hdrDisabledOrUnavailable))
        gates.hdrAvailable = true
        #expect(resolve(gates: gates) == .sdrRendered(format: .heic, reason: .annotationsPresent))
        gates.annotations = false
        #expect(resolve(gates: gates) == .sdrRendered(format: .heic, reason: .nonDefaultExportStyle))
        gates.styleDefault = true
        #expect(resolve(gates: gates) == .sdrRendered(format: .heic, reason: .contentZoomed))
        gates.zoomed = false
        #expect(resolve(gates: gates) == .sdrRendered(format: .heic, reason: .replayBakedBase))
        gates.replay = false
        #expect(resolve(gates: gates) == .sdrRendered(format: .heic, reason: .crossTileSelection))
        gates.crossTile = false
        #expect(resolve(gates: gates) == .hdrPassthrough(format: .heic))
    }

    @Test("OCR, barcode, and pin destinations enforce SDR canonical reasons")
    func specialDestinations() {
        let dirty = GateFlags(annotations: true, styleDefault: false, zoomed: true, replay: true, crossTile: true)
        #expect(resolve(gates: dirty, destination: .ocr, targetFormat: .heic) == .sdrRendered(
            format: .png,
            reason: .sdrOnlyDestination
        ))
        #expect(resolve(gates: dirty, destination: .barcode, targetFormat: nil) == .sdrRendered(
            format: .png,
            reason: .sdrOnlyDestination
        ))
        #expect(resolve(destination: .pin, targetFormat: nil) == .sdrRendered(format: .png, reason: .pinCanonicalSDR))
        let unavailablePin = GateFlags(mode: .sdrOnly)
        #expect(resolve(gates: unavailablePin, destination: .pin, targetFormat: nil) == .sdrRendered(
            format: .png,
            reason: .hdrDisabledOrUnavailable
        ))
    }

    @Test("Single-tile containment handles negative origins, mixed scales, and boundary crossings")
    func singleTileContainmentGeometry() {
        let tileAFrame = CGRect(x: -2000, y: 0, width: 1000, height: 800)
        let tileAPixels = CGSize(width: 2000, height: 1600)
        // Global selection 100x50 pt wholly inside tile A near left edge (2x scale).
        let globalA = CGRect(x: -1900, y: 120, width: 100, height: 50)
        let cropA = HDRExportDecision.singleTilePixelCrop(
            globalSelectionRect: globalA,
            tileFrame: tileAFrame,
            imagePixelSize: tileAPixels
        )
        // Local AppKit in tile A: x=100, top offset = 800 - 170 = 630 -> pixels x=200, y=1260, w=200, h=100.
        #expect(cropA == CGRect(x: 200, y: 1260, width: 200, height: 100))

        let tileBFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let cropB = HDRExportDecision.singleTilePixelCrop(
            globalSelectionRect: CGRect(x: 100, y: 100, width: 100, height: 50),
            tileFrame: tileBFrame,
            imagePixelSize: CGSize(width: 1440, height: 900)
        )
        #expect(cropB == CGRect(x: 100, y: 750, width: 100, height: 50))
        let big2x = HDRExportDecision.singleTilePixelCrop(
            globalSelectionRect: CGRect(x: -2000, y: 0, width: 400, height: 200),
            tileFrame: tileAFrame,
            imagePixelSize: tileAPixels
        )
        #expect(big2x?.size == CGSize(width: 800, height: 400))

        // Crossing x = -1000 boundary returns nil; tolerance accepts tiny float jitter only.
        let crossing = CGRect(x: -1020, y: 120, width: 60, height: 50)
        #expect(HDRExportDecision.singleTilePixelCrop(
            globalSelectionRect: crossing,
            tileFrame: tileAFrame,
            imagePixelSize: tileAPixels
        ) == nil)
        let edgeRect = CGRect(x: tileAFrame.minX, y: 120, width: 100, height: 50)
        #expect(HDRExportDecision.singleTilePixelCrop(
            globalSelectionRect: edgeRect.insetBy(dx: -0.00005, dy: 0),
            tileFrame: tileAFrame,
            imagePixelSize: tileAPixels
        ) != nil)
        #expect(HDRExportDecision.singleTilePixelCrop(
            globalSelectionRect: edgeRect.insetBy(dx: -0.01, dy: 0),
            tileFrame: tileAFrame,
            imagePixelSize: tileAPixels
        ) == nil)
    }
}
