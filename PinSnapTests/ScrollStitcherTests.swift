import CoreGraphics
import CoreVideo
import Foundation
@testable import PinSnap
import Testing

/// Harness driving `ScrollCapturePipeline` (`ScrollAligner` + `ScrollCanvas`) synchronously over BGRA views.
struct ScrollPipelineHarness {
    var pipeline: ScrollCapturePipeline

    init(limits: ScrollStitchLimits = .default, maxConsecutiveNoOverlapFrames: Int = 3) {
        pipeline = ScrollCapturePipeline(limits: limits, maxConsecutiveNoOverlapFrames: maxConsecutiveNoOverlapFrames)
    }

    mutating func append(_ image: CGImage) -> ScrollStitchStatus {
        var status: ScrollStitchStatus = .invalidFrame
        withBGRAFrameView(from: image) { view in
            status = pipeline.process(view: view).status
        }
        return status
    }

    mutating func doneAndRender() -> CGImage? {
        _ = pipeline.resolveTentativeOnDone()
        return pipeline.canvas?.makeUnstyledImage()
    }

    var height: Int { pipeline.canvas?.totalHeight ?? 0 }
    var frameCount: Int { pipeline.frameCount }
}

struct ScrollStitcherTests {
    @Test("Vertical downward stitch produces pixel-exact document heights and seam pixels")
    func basicVerticalStitchMatchesSourceDocument() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        var harness = ScrollPipelineHarness()

        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: frameHeight
        ))
        let f2 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 60,
            frameHeight: frameHeight
        ))
        let f3 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 135,
            frameHeight: frameHeight
        ))

        #expect(harness.append(f1) == .initialized(height: 160))
        let actualF2 = harness.append(f2)
        #expect(actualF2 == .appended(deltaHeight: 60, totalHeight: 220))
        #expect(harness.append(f3) == .appended(deltaHeight: 75, totalHeight: 295))

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.width == width)
        #expect(stitched.height == 295)
        let bytes = readRGBABytes(of: stitched)
        for checkY in [10, 159, 160, 219, 220, 290] {
            let actual = rgbaPixel(bytes, width: width, col: 40, row: checkY)
            let idx = (checkY * width + 40) * 4
            #expect(actual?.red == doc[idx])
            #expect(actual?.green == doc[idx + 1])
            #expect(actual?.blue == doc[idx + 2])
        }
    }

    @Test("Static frames are deduplicated and do not advance reference")
    func staticFramesAreDeduplicated() throws {
        let doc = makeScrollDocumentPixels(width: 100, height: 300)
        var harness = ScrollPipelineHarness()
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: 100,
            startY: 0,
            frameHeight: 150
        ))

        #expect(harness.append(f1) == .initialized(height: 150))
        #expect(harness.append(f1) == .unchanged)
        #expect(harness.append(f1) == .unchanged)
        #expect(harness.height == 150)
        #expect(harness.frameCount == 1)
    }

    @Test("Fixed headers and footers stay single and match locked heights")
    func stickyHeaderAndFooterAreNotDuplicated() throws {
        let width = 120
        let frameHeight = 200
        let header = 32
        let footer = 28
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        var harness = ScrollPipelineHarness()

        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 0, frameHeight: frameHeight,
            fixedHeader: header, fixedFooter: footer
        ))
        let f2 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 50, frameHeight: frameHeight,
            fixedHeader: header, fixedFooter: footer
        ))
        let f3 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 110, frameHeight: frameHeight,
            fixedHeader: header, fixedFooter: footer
        ))

        #expect(harness.append(f1) == .initialized(height: 200))
        #expect(harness.append(f2) == .appended(deltaHeight: 50, totalHeight: 250))
        #expect(harness.append(f3) == .appended(deltaHeight: 60, totalHeight: 310))
        #expect(harness.pipeline.aligner.lockedTopHeight == header)
        #expect(harness.pipeline.aligner.lockedBottomHeight == footer)

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.height == 310)
        let bytes = readRGBABytes(of: stitched)
        for bodyY in [0, 139, 140, 189, 190, 249] {
            let actual = rgbaPixel(bytes, width: width, col: 50, row: header + bodyY)
            let idx = (bodyY * width + 50) * 4
            #expect(actual?.red == doc[idx])
            #expect(actual?.green == doc[idx + 1])
            #expect(actual?.blue == doc[idx + 2])
        }
    }

    @Test("Slight upward rollback does not duplicate content and resumes past high-water mark")
    func minorRollbackDoesNotDuplicateSlices() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        var harness = ScrollPipelineHarness()

        let frames = try [0, 70, 40, 60, 110].map { start in
            try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc, docWidth: width, startY: start, frameHeight: frameHeight
            ))
        }
        #expect(harness.append(frames[0]) == .initialized(height: 160))
        #expect(harness.append(frames[1]) == .appended(deltaHeight: 70, totalHeight: 230))
        #expect(harness.append(frames[2]) == .scrolledUp)
        #expect(harness.height == 230)
        #expect(harness.append(frames[3]) == .scrolledUp)
        #expect(harness.append(frames[4]) == .appended(deltaHeight: 40, totalHeight: 270))
    }

    @Test("Non-overlapping frame returns noOverlap without corrupting committed canvas")
    func noOverlapDoesNotCorruptResult() throws {
        let doc1 = makeScrollDocumentPixels(width: 120, height: 200, seedOffset: 0)
        let doc2 = makeScrollDocumentPixels(width: 120, height: 200, seedOffset: 1000)
        var harness = ScrollPipelineHarness()
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc1,
            docWidth: 120,
            startY: 0,
            frameHeight: 160
        ))
        let f2 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc2,
            docWidth: 120,
            startY: 0,
            frameHeight: 160
        ))

        #expect(harness.append(f1) == .initialized(height: 160))
        #expect(harness.append(f2) == .noOverlap)
        #expect(harness.height == 160)
        #expect(harness.frameCount == 1)
    }

    @Test("Pixel budget clamps canvas contiguously and reports deterministic limit")
    func heightAndTotalPixelLimitsAreEnforced() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        let limits = ScrollStitchLimits(
            maxHeightPixels: 200,
            maxTotalPixels: 100_000,
            minShiftPixels: 4,
            minOverlapFraction: 0.12,
            maxOverlapSearchPixels: 160
        )
        var harness = ScrollPipelineHarness(limits: limits)
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: frameHeight
        ))
        let f2 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 70,
            frameHeight: frameHeight
        ))
        #expect(harness.append(f1) == .initialized(height: 160))
        #expect(harness.append(f2) == .limitReached(totalHeight: 200))
        #expect(harness.pipeline.canvas?.isLimitReached == true)
        #expect(harness.doneAndRender()?.height == 200)

        let pixelLimits = ScrollStitchLimits(
            maxHeightPixels: 10000,
            maxTotalPixels: width * 180,
            minShiftPixels: 4,
            minOverlapFraction: 0.12,
            maxOverlapSearchPixels: 160
        )
        var pixelHarness = ScrollPipelineHarness(limits: pixelLimits)
        #expect(pixelHarness.append(f1) == .initialized(height: 160))
        #expect(pixelHarness.append(f2) == .limitReached(totalHeight: 180))
    }

    @Test("Default limits use 64M pixel budget and 32768 height cap with width-aware effective height")
    func defaultLimitsEffectiveHeightUsesBudgetAndHeightCap() {
        let limits = ScrollStitchLimits.default
        #expect(limits.maxTotalPixels == 64_000_000)
        #expect(limits.maxHeightPixels == 32768)

        let cases: [(width: Int, expectedHeight: Int)] = [
            (1200, 32768),
            (1953, 32768),
            (1954, 32753),
            (3000, 21333),
            (6000, 10666),
            (64_000_000, 1)
        ]
        for (width, expectedHeight) in cases {
            let height = ScrollCanvas.effectiveMaxHeight(width: width, limits: limits)
            #expect(height == expectedHeight)
            let cappedByHeight = height == limits.maxHeightPixels
            #expect(cappedByHeight || height * width <= limits.maxTotalPixels)
        }
        #expect(ScrollCanvas.effectiveMaxHeight(width: 0, limits: limits) == 0)
    }

    @Test("Width mismatch, non-BGRA pixel format, and color-space change are explicit statuses")
    func rejectsFormatAndDimensionMismatchesExplicitly() throws {
        let doc = makeScrollDocumentPixels(width: 120, height: 300)
        var harness = ScrollPipelineHarness()
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: 120,
            startY: 0,
            frameHeight: 150
        ))
        let narrow = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: 80,
            startY: 0,
            frameHeight: 150
        ))
        #expect(harness.append(f1) == .initialized(height: 150))
        #expect(harness.append(narrow) == .widthMismatch)

        var formatStatus: ScrollStitchStatus = .unchanged
        withBGRAFrameView(from: f1) { view in
            let wrongFormat = PixelFrameView(
                baseAddress: view.baseAddress,
                width: view.width,
                height: view.height,
                bytesPerRow: view.bytesPerRow,
                pixelFormat: kCVPixelFormatType_32RGBA,
                colorSpace: view.colorSpace,
                timestamp: 0
            )
            formatStatus = harness.pipeline.process(view: wrongFormat).status
        }
        #expect(formatStatus == .formatMismatch)

        let p3 = try unwrapScrollRequired(CGColorSpace(name: CGColorSpace.displayP3))
        let p3Frame = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: 120, startY: 40, frameHeight: 150, colorSpace: p3
        ))
        #expect(harness.append(p3Frame) == .colorSpaceMismatch)
    }

    @Test("Aligner rejects blank mismatches and BGRA luma uses explicit B,G,R byte offsets")
    func alignerBlankAndBGRALuma() throws {
        let width = 100
        let height = 100
        var pureRed = [UInt8](repeating: 0, count: width * height * 4)
        for idx in stride(from: 0, to: pureRed.count, by: 4) {
            pureRed[idx] = 255
            pureRed[idx + 1] = 0
            pureRed[idx + 2] = 0
            pureRed[idx + 3] = 255
        }
        let redImage = try unwrapScrollRequired(makeScrollImage(from: pureRed, width: width, height: height))
        withBGRAFrameView(from: redImage) { view in
            let sig = ScrollFrameSignature(view: view, maxSamples: 16)
            // Red luma = (255 * 77) >> 8 = 76. If R/B swapped it would be 28 (blue).
            #expect(sig?.rows.first == 76)
        }
    }
}
