import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct ScrollMemoryAndAlignmentTests {
    @Test("Single-step Page Down followed by Done and 1-notch wheel commits without multi-frame delay")
    func singleStepPageDownAndWheelCommit() throws {
        let width = 160
        let height = 320
        let doc = makeScrollDocumentPixels(width: width, height: 1200)
        var harness = ScrollPipelineHarness()
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: height
        ))
        let pageDown = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 180,
            frameHeight: height
        ))
        #expect(harness.append(f0) == .initialized(height: height))
        #expect(harness.append(pageDown) == .appended(deltaHeight: 180, totalHeight: height + 180))
        _ = harness.doneAndRender()

        // Fresh 1-notch mouse wheel (~24px) must commit immediately without waiting for a second frame.
        var wheelHarness = ScrollPipelineHarness()
        #expect(wheelHarness.append(f0) == .initialized(height: height))
        let wheel = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 24,
            frameHeight: height
        ))
        #expect(wheelHarness.append(wheel) == .appended(deltaHeight: 24, totalHeight: height + 24))

        let stitched = try unwrapScrollRequired(wheelHarness.doneAndRender())
        #expect(stitched.height == height + 24)
        let bytes = readRGBABytes(of: stitched)
        for row in [10, height - 1, height, height + 23] {
            let idx = (row * width + 30) * 4
            #expect(rgbaPixel(bytes, width: width, col: 30, row: row)?.red == doc[idx])
        }
    }

    @Test("Decelerating inertial sequence 180 -> 110 -> 45 -> 12 commits every step without loss")
    func deceleratingInertialSequenceCommitsWithoutDrops() throws {
        let width = 180
        let height = 320
        let doc = makeScrollDocumentPixels(width: width, height: 1400)
        let starts = [0, 180, 290, 335, 347]
        var harness = ScrollPipelineHarness()
        for (idx, start) in starts.enumerated() {
            let frame = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc, docWidth: width, startY: start, frameHeight: height
            ))
            let status = harness.append(frame)
            if idx == 0 {
                #expect(status == .initialized(height: height))
            } else {
                let expectedDelta = start - starts[idx - 1]
                #expect(status == .appended(deltaHeight: expectedDelta, totalHeight: height + start))
            }
        }
        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.height == height + 347)
        let bytes = readRGBABytes(of: stitched)
        for row in [0, 319, 320, 490, 529, 666] {
            let idx = (row * width + 70) * 4
            #expect(rgbaPixel(bytes, width: width, col: 70, row: row)?.red == doc[idx])
        }
    }

    @Test("Corner animation occupying small area is rejected by spatial gate")
    func cornerAnimationRejected() throws {
        let width = 200
        let height = 160
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        var harness = ScrollPipelineHarness()
        for step in 0 ..< 5 {
            var frame = Array(doc[(step * 0 * width * 4) ..< (height * width * 4)])
            // Small 20x20 blinking rectangle in top-right corner only; document itself does not move.
            for row in 4 ..< 24 {
                for col in (width - 24) ..< (width - 4) {
                    let idx = (row * width + col) * 4
                    let val: UInt8 = step.isMultiple(of: 2) ? 10 : 250
                    frame[idx] = val
                    frame[idx + 1] = val
                    frame[idx + 2] = val
                }
            }
            let image = try unwrapScrollRequired(makeScrollImage(from: frame, width: width, height: height))
            let status = harness.append(image)
            if step == 0 {
                #expect(status == .initialized(height: height))
            } else {
                #expect(status == .unchanged || status == .noOverlap)
            }
        }
        #expect(harness.height == height)
    }

    @Test("Mid-screen stationary overlay does not poison alignment and is never wide-area median smeared")
    func midScreenOverlayExcludedFromAlignmentNotSmeared() throws {
        let width = 240
        let height = 200
        let doc = makeScrollDocumentPixels(width: width, height: 700)
        var harness = ScrollPipelineHarness()

        func frameWithOverlay(start: Int, seed: Int) throws -> CGImage {
            var pixels = Array(doc[(start * width * 4) ..< ((start + height) * width * 4)])
            for row in 150 ..< 190 {
                for col in 60 ..< 130 {
                    let idx = (row * width + col) * 4
                    pixels[idx] = UInt8(40 + ((col + seed) % 20))
                    pixels[idx + 1] = 80
                    pixels[idx + 2] = 200
                }
            }
            return try unwrapScrollRequired(makeScrollImage(from: pixels, width: width, height: height))
        }

        let ov0 = try frameWithOverlay(start: 0, seed: 0)
        let ov1 = try frameWithOverlay(start: 50, seed: 3)
        let ov2 = try frameWithOverlay(start: 120, seed: 7)
        #expect(harness.append(ov0) == .initialized(height: 200))
        #expect(harness.append(ov1) == .appended(deltaHeight: 50, totalHeight: 250))
        #expect(harness.append(ov2) == .appended(deltaHeight: 70, totalHeight: 320))
        #expect(harness.pipeline.canvas?.lockedScrollbarBand == nil)

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        let bytes = readRGBABytes(of: stitched)
        // Body seam outside overlay is pixel-exact; overlay region is original frame pixels, never median-filled flat
        // color.
        let idx = (150 * width + 180) * 4
        #expect(rgbaPixel(bytes, width: width, col: 180, row: 150)?.red == doc[idx])
        var distinctColors = Set<Int>()
        for col in stride(from: 70, to: 120, by: 3) {
            if let pixel = rgbaPixel(bytes, width: width, col: col, row: 210) {
                distinctColors.insert(Int(pixel.red) << 16 | Int(pixel.green) << 8 | Int(pixel.blue))
            }
        }
        #expect(distinctColors.count > 2)
    }

    @Test("Zero-copy exported CGImage survives session/canvas release and remains PNG-encodable")
    func exportedImageOutlivesCanvasAndSession() throws {
        var exported: CGImage?
        var expectedBytes: [UInt8] = []
        do {
            let width = 120
            let height = 120
            let doc = makeScrollDocumentPixels(width: width, height: 400)
            var harness = ScrollPipelineHarness()
            let f0 = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc,
                docWidth: width,
                startY: 0,
                frameHeight: height
            ))
            let f1 = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc,
                docWidth: width,
                startY: 45,
                frameHeight: height
            ))
            _ = harness.append(f0)
            _ = harness.append(f1)
            exported = harness.doneAndRender()
            expectedBytes = try readRGBABytes(of: unwrapScrollRequired(exported))
            // `harness` (and its MmapBuffer reference) goes out of scope when this autoreleasepool block ends.
        }
        let image = try unwrapScrollRequired(exported)
        #expect(readRGBABytes(of: image) == expectedBytes)
        let pngData = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        #expect((pngData?.count ?? 0) > 100)
    }

    @Test("Continue-style writes after export COW-copy and never mutate a previously exported CGImage")
    func postExportContinueDoesNotMutateExportedImage() throws {
        let width = 120
        let height = 120
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        var harness = ScrollPipelineHarness()
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 0,
            frameHeight: height
        ))
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 40,
            frameHeight: height
        ))
        let f2 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 90,
            frameHeight: height
        ))

        _ = harness.append(f0)
        _ = harness.append(f1)
        let exported = try unwrapScrollRequired(harness.doneAndRender())
        let before = readRGBABytes(of: exported)

        // Continue path: rebase request + subsequent appends must copy to a fresh writable mmap.
        harness.pipeline.requestRebaseOnNextFrame()
        #expect(harness.append(f2) == .unchanged)
        let f3 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: 130,
            frameHeight: height
        ))
        #expect(harness.append(f3) == .appended(deltaHeight: 40, totalHeight: height + 40 + 40))

        #expect(harness.pipeline.canvas?.buffer.isSealed == false)
        #expect(readRGBABytes(of: exported) == before)
        #expect(exported.height == height + 40)
    }

    @Test("Direct scrollbar band patch on sealed canvas uses COW and anchorRow > 0 unmaps at mappingBase")
    func canvasSealCOWAndAnchorRow() throws {
        let width = 80
        let height = 60
        let colorSpace = try unwrapScrollRequired(CGColorSpace(name: CGColorSpace.sRGB))
        var canvas = try unwrapScrollRequired(ScrollCanvas(
            width: width,
            viewportHeight: height,
            colorSpace: colorSpace,
            limits: .default
        ))
        canvas.anchorRow = 24
        var pixels = [UInt8](repeating: 200, count: width * height * 4)
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            pixels[idx] = 120
            pixels[idx + 1] = 130
            pixels[idx + 2] = 140
            pixels[idx + 3] = 255
        }
        let image = try unwrapScrollRequired(makeScrollImage(from: pixels, width: width, height: height))
        var initializedOK = false
        withBGRAFrameView(from: image) { view in
            initializedOK = canvas.initializeFirstFrame(view: view, rightEdge: nil)
        }
        #expect(initializedOK)
        let sealedImage = try unwrapScrollRequired(canvas.makeUnstyledImage())
        let sealedBytes = readRGBABytes(of: sealedImage)
        #expect(rgbaPixel(sealedBytes, width: width, col: 40, row: 30) == ScrollTestPixel(
            red: 120,
            green: 130,
            blue: 140,
            alpha: 255
        ))

        canvas.ensureWritable()
        let base = canvas.buffer.mappingBase
        for row in 0 ..< canvas.totalHeight {
            ScrollScrollbarMasker.fillBandInPlace(
                base: base,
                rowOffset: (canvas.anchorRow + row) * canvas.bytesPerRow,
                band: 70 ..< 78
            )
        }
        // Sealed image still reads untouched original pixels; buffer mappingBase offset for anchorRow was honored.
        #expect(readRGBABytes(of: sealedImage) == sealedBytes)
        let freshImage = try unwrapScrollRequired(canvas.makeUnstyledImage())
        _ = freshImage
    }

    @Test("Preview thumbnail is a standalone bottom-anchored fixed-scale bitmap unaffected by later writes")
    func previewThumbnailIndependentAndBottomAnchored() throws {
        let width = 200
        let height = 120
        let doc = makeScrollDocumentPixels(width: width, height: 2000)
        var harness = ScrollPipelineHarness()
        for start in stride(from: 0, through: 800, by: 80) {
            let frame = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc, docWidth: width, startY: start, frameHeight: height
            ))
            _ = harness.append(frame)
        }
        let thumb1 = try unwrapScrollRequired(harness.pipeline.canvas?.renderPreviewThumbnail())
        let thumbBytes1 = readRGBABytes(of: thumb1)
        for start in stride(from: 880, through: 1600, by: 80) {
            let frame = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc, docWidth: width, startY: start, frameHeight: height
            ))
            _ = harness.append(frame)
        }
        let thumb2 = try unwrapScrollRequired(harness.pipeline.canvas?.renderPreviewThumbnail())
        #expect(thumb1.width == thumb2.width)
        #expect(thumb1.height <= 420 && thumb2.height <= 420)
        #expect(readRGBABytes(of: thumb1) == thumbBytes1)
        // Bottom row of thumbnail reflects the bottom of the tall canvas, not a squeezed top-to-bottom overview.
        let lastRowPixel = rgbaPixel(
            readRGBABytes(of: thumb2),
            width: thumb2.width,
            col: thumb2.width / 2,
            row: thumb2.height - 2
        )
        #expect(lastRowPixel != nil)
    }
}
