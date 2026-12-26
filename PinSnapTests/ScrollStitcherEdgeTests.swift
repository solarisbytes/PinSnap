import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct ScrollStitcherEdgeTests {
    @Test("Short fixed headers/footers (3.75% each) on tall viewport stay locked and exact")
    func realisticNarrowStickyBarsAreDetectedAndNotDuplicated() throws {
        let width = 200
        let frameHeight = 1600
        let header = 60
        let footer = 60
        let doc = makeScrollDocumentPixels(width: width, height: 2400)
        var harness = ScrollPipelineHarness()

        let starts = [0, 100, 215, 310]
        for (idx, start) in starts.enumerated() {
            let frame = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc,
                docWidth: width,
                startY: start,
                frameHeight: frameHeight,
                fixedHeader: header,
                fixedFooter: footer
            ))
            let status = harness.append(frame)
            if idx == 0 {
                #expect(status == .initialized(height: 1600))
            } else {
                #expect(status == .appended(deltaHeight: start - starts[idx - 1], totalHeight: frameHeight + start))
            }
        }
        #expect(harness.pipeline.aligner.lockedTopHeight == header)
        #expect(harness.pipeline.aligner.lockedBottomHeight == footer)

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.height == 1910)
        let bytes = readRGBABytes(of: stitched)
        let bodyEnd = 1910 - footer
        for bodyY in [0, 1479, 1480, 1579, 1580, bodyEnd - header - 1] {
            let actual = rgbaPixel(bytes, width: width, col: 60, row: header + bodyY)
            let idx = (bodyY * width + 60) * 4
            #expect(actual?.red == doc[idx])
            #expect(actual?.green == doc[idx + 1])
            #expect(actual?.blue == doc[idx + 2])
        }
    }

    @Test("Slow 2px and 3px micro-scrolls defer without noOverlap and stitch once reaching 4px")
    func tinySlowShiftsDeferWithoutFalseNoOverlap() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeScrollDocumentPixels(width: width, height: 400)
        var harness = ScrollPipelineHarness()
        let offsets = [0, 2, 3, 4]
        let statuses = try offsets.map { offset -> ScrollStitchStatus in
            let frame = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc, docWidth: width, startY: offset, frameHeight: frameHeight
            ))
            return harness.append(frame)
        }
        #expect(statuses[0] == .initialized(height: 160))
        #expect(statuses[1] == .unchanged)
        #expect(statuses[2] == .unchanged)
        #expect(statuses[3] == .appended(deltaHeight: 4, totalHeight: 164))

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        let bytes = readRGBABytes(of: stitched)
        let idx = (163 * width + 40) * 4
        let pixel = rgbaPixel(bytes, width: width, col: 40, row: 163)
        #expect(pixel?.red == doc[idx])
        #expect(pixel?.green == doc[idx + 1])
        #expect(pixel?.blue == doc[idx + 2])
    }

    @Test("Display P3 is preserved and mismatched frame heights are rejected explicitly")
    func rollbackAndColorSpaceAndHeightMismatch() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        let p3 = try unwrapScrollRequired(CGColorSpace(name: CGColorSpace.displayP3))
        var harness = ScrollPipelineHarness()
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 0, frameHeight: frameHeight, colorSpace: p3
        ))
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 70, frameHeight: frameHeight, colorSpace: p3
        ))
        let fUp = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 45, frameHeight: frameHeight, colorSpace: p3
        ))
        let shortFrame = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 115, frameHeight: frameHeight - 20, colorSpace: p3
        ))
        let f2 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 115, frameHeight: frameHeight, colorSpace: p3
        ))

        #expect(harness.append(f0) == .initialized(height: 160))
        #expect(harness.append(f1) == .appended(deltaHeight: 70, totalHeight: 230))
        #expect(harness.append(fUp) == .scrolledUp)
        #expect(harness.append(shortFrame) == .invalidFrame)
        #expect(harness.append(f2) == .appended(deltaHeight: 45, totalHeight: 275))

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.colorSpace?.name == CGColorSpace.displayP3)
        #expect(stitched.height == 275)
        let out = readRGBABytes(of: stitched)
        let expected = try readRGBABytes(of: unwrapScrollRequired(p3DocImage(
            doc: doc,
            width: width,
            height: 600,
            p3: p3
        )))
        for checkY in [229, 230, 274] {
            #expect(
                rgbaPixel(out, width: width, col: 45, row: checkY) ==
                    rgbaPixel(expected, width: width, col: 45, row: checkY)
            )
        }
    }

    @Test("Contiguous canvas stays exact across many appends with moving scrollbar and no slice merging")
    func scrollbarMotionAndManyAppendsStayExact() throws {
        let width = 200
        let frameHeight = 120
        let doc = makeScrollDocumentPixels(width: width, height: 1200)
        var harness = ScrollPipelineHarness()

        func frame(offset: Int, thumbY: Int) throws -> CGImage {
            var pixels = Array(doc[(offset * width * 4) ..< ((offset + frameHeight) * width * 4)])
            for row in 0 ..< frameHeight {
                let isThumb = (thumbY ..< (thumbY + 20)).contains(row)
                for col in (width - 10) ..< width {
                    let idx = (row * width + col) * 4
                    let val: UInt8 = isThumb ? 40 : 240
                    pixels[idx] = val
                    pixels[idx + 1] = val
                    pixels[idx + 2] = val
                }
            }
            return try unwrapScrollRequired(makeScrollImage(from: pixels, width: width, height: frameHeight))
        }

        _ = try harness.append(unwrapScrollRequired(frame(offset: 0, thumbY: 5)))
        var offset = 0
        for step in 1 ... 28 {
            offset += 25
            let status = try harness.append(unwrapScrollRequired(frame(offset: offset, thumbY: (step * 3) % 90)))
            #expect(status == .appended(deltaHeight: 25, totalHeight: frameHeight + offset))
        }
        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.height == frameHeight + offset)
        let bytes = readRGBABytes(of: stitched)
        let checkY = stitched.height - 15
        let actual = rgbaPixel(bytes, width: width, col: 50, row: checkY)
        let idx = (checkY * width + 50) * 4
        #expect(actual?.red == doc[idx])
        #expect(actual?.green == doc[idx + 1])
        #expect(actual?.blue == doc[idx + 2])
    }

    @Test("Local footer hover/badge changes do not shrink locked bottom or lose body content")
    func partialFooterChangePreservesLockedBottomAndBodySeam() throws {
        let width = 160
        let frameHeight = 400
        let header = 40
        let footer = 40
        let doc = makeScrollDocumentPixels(width: width, height: 900)
        var harness = ScrollPipelineHarness()

        func frame(start: Int, banner: Bool) throws -> CGImage {
            let base = try unwrapScrollRequired(makeScrollFrameImage(
                docPixels: doc, docWidth: width, startY: start, frameHeight: frameHeight,
                fixedHeader: header, fixedFooter: footer
            ))
            guard banner else { return base }
            var pixels = readRGBABytes(of: base)
            for row in (frameHeight - footer) ..< (frameHeight - footer + 20) {
                for col in 0 ..< width {
                    let idx = (row * width + col) * 4
                    pixels[idx] = 250
                    pixels[idx + 1] = 200
                    pixels[idx + 2] = 40
                }
            }
            return try unwrapScrollRequired(makeScrollImage(from: pixels, width: width, height: frameHeight))
        }

        let foot0 = try frame(start: 0, banner: false)
        let foot1 = try frame(start: 60, banner: false)
        #expect(harness.append(foot0) == .initialized(height: 400))
        #expect(harness.append(foot1) == .appended(deltaHeight: 60, totalHeight: 460))
        #expect(harness.pipeline.aligner.lockedBottomHeight == footer)
        let foot2 = try frame(start: 130, banner: true)
        #expect(harness.append(foot2) == .appended(deltaHeight: 70, totalHeight: 530))
        #expect(harness.pipeline.aligner.lockedBottomHeight == footer)

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        let bytes = readRGBABytes(of: stitched)
        let checkBodyY = 445
        let actual = rgbaPixel(bytes, width: width, col: 50, row: header + checkBodyY)
        let idx = (checkBodyY * width + 50) * 4
        #expect(actual?.red == doc[idx])
        #expect(actual?.green == doc[idx + 1])
        #expect(actual?.blue == doc[idx + 2])
    }

    private func p3DocImage(doc: [UInt8], width: Int, height: Int, p3: CGColorSpace) throws -> CGImage {
        var copy = doc
        let context = CGContext(
            data: &copy,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: p3,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
        return try unwrapScrollRequired(context?.makeImage())
    }
}
