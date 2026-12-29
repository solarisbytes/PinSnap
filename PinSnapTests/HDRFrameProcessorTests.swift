import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing

struct HDRFrameProcessorTests {
    @Test("Source headroom validation requires extended RGB color space and finite headroom > 1")
    func headroomValidation() throws {
        guard #available(macOS 15.0, *) else { return }
        let valid = try HDRTestFixtures.makeExtendedHDRImage(headroom: 2.5)
        #expect(HDRFrameProcessor.validatedSourceHeadroom(for: valid) == Float(2.5))
        let headroomOne = try HDRTestFixtures.makeExtendedHDRImage(headroom: 1.0)
        #expect(HDRFrameProcessor.validatedSourceHeadroom(for: headroomOne) == nil)
        let unknownHeadroom = try HDRTestFixtures.makeExtendedHDRImage(headroom: nil)
        #expect(HDRFrameProcessor.validatedSourceHeadroom(for: unknownHeadroom) == nil)
        // Never attach unverified sourceHeadroom (0 or negative) to tone mapping.
        let sdr = try HDRTestFixtures.makeSDRImage()
        #expect(HDRFrameProcessor.validatedSourceHeadroom(for: sdr) == nil)
    }

    @Test("16F independent crop preserves >1 EDR values, bpc=16, color space, and re-attached headroom")
    func cropPreservesExtendedValuesAndHeadroom() throws {
        guard #available(macOS 15.0, *) else { return }
        for spaceName in [CGColorSpace.extendedDisplayP3, CGColorSpace.extendedSRGB] {
            let source = try HDRTestFixtures.makeExtendedHDRImage(
                width: 160,
                height: 100,
                colorSpaceName: spaceName,
                headroom: 2.5
            )
            // Crop left bright quarter (values > 1) and right dark quarter separately.
            let brightCrop = try #require(HDRFrameProcessor.cropHDRImage(
                source,
                pixelRect: CGRect(x: 10, y: 20, width: 30, height: 40),
                sourceHeadroom: 2.5
            ))
            #expect(brightCrop.width == 30)
            #expect(brightCrop.height == 40)
            #expect(brightCrop.bitsPerComponent == 16)
            #expect(brightCrop.bitmapInfo.contains(.floatComponents))
            #expect(abs(brightCrop.contentHeadroom - 2.5) < 0.001)
            #expect(brightCrop.colorSpace?.name == spaceName)
            let brightStats = try HDRTestFixtures.redStats(in: brightCrop)
            #expect(brightStats.min > 1.5, "Expected EDR red values > 1, got \(brightStats.min)")

            let darkCrop = try #require(HDRFrameProcessor.cropHDRImage(
                source,
                pixelRect: CGRect(x: 120, y: 20, width: 30, height: 40),
                sourceHeadroom: 2.5
            ))
            let darkStats = try HDRTestFixtures.redStats(in: darkCrop)
            #expect(darkStats.max < 1.0, "Expected dark-side red values < 1, got \(darkStats.max)")
            #expect(darkStats.max < brightStats.min)

            // Independent buffer check: output provider is sized to crop, not full 160x100 source buffer.
            #expect(HDRTestFixtures.providerByteCount(brightCrop) < HDRTestFixtures.providerByteCount(source))
            #expect(HDRTestFixtures.providerByteCount(brightCrop) > 0)
        }
    }

    @Test("16F crop clamps out-of-bounds rects and refuses invalid headroom or cancellation")
    func cropBoundsAndInvalidHeadroom() throws {
        guard #available(macOS 15.0, *) else { return }
        let source = try HDRTestFixtures.makeExtendedHDRImage(width: 100, height: 80, headroom: 2.0)
        let clamped = try #require(HDRFrameProcessor.cropHDRImage(
            source,
            pixelRect: CGRect(x: 90, y: 70, width: 50, height: 50),
            sourceHeadroom: 2.0
        ))
        #expect(clamped.width == 10)
        #expect(clamped.height == 10)
        #expect(HDRFrameProcessor.cropHDRImage(source, pixelRect: .zero, sourceHeadroom: 2.0) == nil)
        #expect(HDRFrameProcessor.cropHDRImage(
            source,
            pixelRect: CGRect(x: 0, y: 0, width: 10, height: 10),
            sourceHeadroom: 1.0
        ) == nil)
        #expect(HDRFrameProcessor.cropHDRImage(
            source,
            pixelRect: CGRect(x: 0, y: 0, width: 10, height: 10),
            sourceHeadroom: .nan
        ) == nil)
    }

    @Test("CIToneMapHeadroom wrapper produces independent 8-bit sRGB SDR image without mutating HDR source")
    func toneMapProducesIndependent8BitSRGB() throws {
        guard #available(macOS 15.0, *) else { return }
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 120, height: 80, headroom: 2.5)
        let sdr = try HDRFrameProcessor.makeToneMappedSDRImage(from: hdr, sourceHeadroom: 2.5)
        #expect(sdr.bitsPerComponent == 8)
        #expect(!sdr.bitmapInfo.contains(.floatComponents))
        #expect(sdr.width == 120 && sdr.height == 80)
        #expect(sdr.colorSpace?.name == CGColorSpace(name: CGColorSpace.sRGB)?.name)
        #expect(sdr.contentHeadroom <= 1.05)
        // Verify tone-mapped SDR retains spatial structure: bright left half brighter than dark right half.
        let gray = try HDRTestFixtures.readGray8Pixels(sdr)
        var leftSum = 0
        var rightSum = 0
        for row in 0 ..< 80 {
            for col in 0 ..< 60 {
                leftSum += Int(gray[(row * 120 + col) * 4])
            }
            for col in 60 ..< 120 {
                rightSum += Int(gray[(row * 120 + col) * 4])
            }
        }
        let leftMean = Double(leftSum) / (60.0 * 80.0)
        let rightMean = Double(rightSum) / (60.0 * 80.0)
        #expect(leftMean > rightMean + 20, "Expected brighter left half: left=\(leftMean), right=\(rightMean)")
        #expect(leftMean <= 255)
        #expect(HDRTestFixtures.providerByteCount(sdr) < HDRTestFixtures.providerByteCount(hdr))

        // Invalid sourceHeadroom values are rejected rather than guessed.
        for bad in [Float(0), 1.0, -2.0, .nan, .infinity] {
            #expect(throws: (any Error).self) {
                _ = try HDRFrameProcessor.makeToneMappedSDRImage(from: hdr, sourceHeadroom: bad)
            }
        }
        // Injected missing filter triggers deterministic failure (caller falls back to native SDR capture).
        #expect(throws: HDRFrameError.self) {
            _ = try HDRFrameProcessor.makeToneMappedSDRImage(
                from: hdr,
                sourceHeadroom: 2.5,
                filterName: "PinSnapNonexistentToneMapFilter"
            )
        }
        // Source HDR remains unmodified with original headroom.
        #expect(abs(hdr.contentHeadroom - 2.5) < 0.001)
    }

    @Test("HDR HEIC encoder produces HEIC UTI with ISO gain map and valid SDR base")
    func encodeHDRHEICProducesGainMapFile() throws {
        guard #available(macOS 15.0, *) else { return }
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 96, height: 64, headroom: 2.5)
        let data = try ImageExportEncoder.encodeHDRHEIC(hdr, quality: 0.9)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            Issue.record("Expected HEIC CGImageSource")
            return
        }
        #expect(CGImageSourceGetType(source) as String? == "public.heic")
        #expect(HDRTestFixtures.hasISOAuxiliaryData(in: data))
        let base = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(base.width == 96 && base.height == 64)
        #expect(base.contentHeadroom <= 1.05)
    }

    @Test("Headroom-zero unverified frame downgrades to SDR with hdrDisabledOrUnavailable and never guesses metadata")
    func unverifiedHeadroomDecisionFallback() throws {
        let sdrOnlyFrame = try CapturedFrame.sdrOnly(HDRTestFixtures.makeSDRImage())
        #expect(sdrOnlyFrame.hdrImage == nil)
        #expect(sdrOnlyFrame.sourceHeadroom == 1)
        let rep = HDRExportDecision.resolveRepresentation(
            mode: .hdrRequested,
            hdrAvailable: sdrOnlyFrame.hdrImage != nil,
            hasAnnotations: false,
            isExportStyleDefault: true,
            isContentZoomed: false,
            isReplayBakedBase: false,
            selectionCrossesStitchedTiles: false,
            destination: .savePanel,
            targetFormat: .heic
        )
        #expect(rep == .sdrRendered(format: .heic, reason: .hdrDisabledOrUnavailable))
    }
}
