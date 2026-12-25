import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct ScrollStitcherTests {
    private struct RGBPixel: Equatable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
    }

    /// Generates a test "long document" pixel buffer with unique horizontal texture features (unique row color and
    /// horizontal stripes per row, simulating real text lines).
    private func makeDocumentPixels(width: Int, height: Int, seedOffset: Int = 0) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let docY = row + seedOffset
            let band = (docY / 10) % 7
            let isLineRow = (docY % 12) < 5
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                if isLineRow {
                    let wave = ((col * (3 + band) + docY * 17) ^ (docY * 31)) & 0xFF
                    pixels[idx] = UInt8((wave + docY * 5 + band * 29) & 0xFF)
                    pixels[idx + 1] = UInt8((wave + docY * 11 + col * 3) & 0xFF)
                    pixels[idx + 2] = UInt8((wave + docY * 19 + band * 47) & 0xFF)
                    pixels[idx + 3] = 255
                } else {
                    // Light gray background with slight horizontal variation so rows are distinguishable and resemble
                    // real page layout.
                    let tint = UInt8(220 + ((docY + col / 8) % 30))
                    pixels[idx] = tint
                    pixels[idx + 1] = UInt8(215 + ((docY * 3 + col / 6) % 35))
                    pixels[idx + 2] = UInt8(210 + ((docY * 7 + col / 10) % 40))
                    pixels[idx + 3] = 255
                }
            }
        }
        return pixels
    }

    private func makeImage(from pixels: [UInt8], width: Int, height: Int) throws -> CGImage {
        var copy = pixels
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &copy,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return image
    }

    private func makeUniformImage(width: Int, height: Int, value: UInt8) throws -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for idx in 0 ..< (width * height) {
            pixels[idx * 4] = value
            pixels[idx * 4 + 1] = value
            pixels[idx * 4 + 2] = value
            pixels[idx * 4 + 3] = 255
        }
        return try makeImage(from: pixels, width: width, height: height)
    }

    private func sliceFrame(
        from doc: [UInt8],
        docWidth: Int,
        startY: Int,
        height: Int,
        fixedHeader: Int = 0,
        fixedFooter: Int = 0
    ) throws -> CGImage {
        var frame = [UInt8](repeating: 255, count: docWidth * height * 4)
        let bytesPerRow = docWidth * 4
        for row in 0 ..< height {
            if row < fixedHeader {
                let red = UInt8((30 + row * 2) & 0xFF)
                for col in 0 ..< docWidth {
                    let idx = row * bytesPerRow + col * 4
                    frame[idx] = red
                    frame[idx + 1] = UInt8((60 + (col % 40)) & 0xFF)
                    frame[idx + 2] = 140
                    frame[idx + 3] = 255
                }
            } else if row >= height - fixedFooter {
                let localY = row - (height - fixedFooter)
                for col in 0 ..< docWidth {
                    let idx = row * bytesPerRow + col * 4
                    frame[idx] = 180
                    frame[idx + 1] = UInt8((40 + localY * 3) & 0xFF)
                    frame[idx + 2] = UInt8((90 + (col % 30)) & 0xFF)
                    frame[idx + 3] = 255
                }
            } else {
                let srcY = startY + (row - fixedHeader)
                let srcOffset = srcY * bytesPerRow
                let dstOffset = row * bytesPerRow
                frame[dstOffset ..< (dstOffset + bytesPerRow)] = doc[srcOffset ..< (srcOffset + bytesPerRow)]
            }
        }
        return try makeImage(from: frame, width: docWidth, height: height)
    }

    private func samplePixel(in image: CGImage, col: Int, row: Int) -> RGBPixel {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 0, count: 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return RGBPixel(red: 0, green: 0, blue: 0)
        }
        let drawY = -(image.height - 1 - row)
        context.draw(image, in: CGRect(x: -col, y: drawY, width: image.width, height: image.height))
        return RGBPixel(red: pixel[0], green: pixel[1], blue: pixel[2])
    }

    @Test("Vertical downward scroll stitching produces height and pixels exactly matching the original document")
    func basicVerticalStitchMatchesSourceDocument() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeDocumentPixels(width: width, height: 600)
        var stitcher = ScrollStitcher()

        let f1 = try sliceFrame(from: doc, docWidth: width, startY: 0, height: frameHeight)
        let f2 = try sliceFrame(from: doc, docWidth: width, startY: 60, height: frameHeight)
        let f3 = try sliceFrame(from: doc, docWidth: width, startY: 135, height: frameHeight)

        #expect(stitcher.appendFrame(f1) == .initialized(height: 160))
        #expect(stitcher.appendFrame(f2) == .appended(deltaHeight: 60, totalHeight: 220))
        #expect(stitcher.appendFrame(f3) == .appended(deltaHeight: 75, totalHeight: 295))

        let stitched = try #require(stitcher.renderStitchedImage())
        #expect(stitched.width == width)
        #expect(stitched.height == 295)

        // Spot-check that pixels immediately around the stitch seam match exactly.
        for checkY in [10, 159, 160, 219, 220, 290] {
            let actual = samplePixel(in: stitched, col: 40, row: checkY)
            let idx = (checkY * width + 40) * 4
            #expect(actual == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
        }
    }

    @Test("Static frame deduplication does not increase height")
    func staticFramesAreDeduplicated() throws {
        let doc = makeDocumentPixels(width: 100, height: 300)
        var stitcher = ScrollStitcher()
        let f1 = try sliceFrame(from: doc, docWidth: 100, startY: 0, height: 150)

        #expect(stitcher.appendFrame(f1) == .initialized(height: 150))
        #expect(stitcher.appendFrame(f1) == .unchanged)
        #expect(stitcher.appendFrame(f1) == .unchanged)
        #expect(stitcher.totalHeight == 150)
        #expect(stitcher.frameCount == 1)
    }

    @Test("Fixed headers and footers do not appear repeatedly in the stitched result")
    func stickyHeaderAndFooterAreNotDuplicated() throws {
        let width = 120
        let frameHeight = 200
        let header = 32
        let footer = 28
        let doc = makeDocumentPixels(width: width, height: 600)
        var stitcher = ScrollStitcher()

        let f1 = try sliceFrame(
            from: doc,
            docWidth: width,
            startY: 0,
            height: frameHeight,
            fixedHeader: header,
            fixedFooter: footer
        )
        let f2 = try sliceFrame(
            from: doc,
            docWidth: width,
            startY: 50,
            height: frameHeight,
            fixedHeader: header,
            fixedFooter: footer
        )
        let f3 = try sliceFrame(
            from: doc,
            docWidth: width,
            startY: 110,
            height: frameHeight,
            fixedHeader: header,
            fixedFooter: footer
        )

        #expect(stitcher.appendFrame(f1) == .initialized(height: 200))
        #expect(stitcher.appendFrame(f2) == .appended(deltaHeight: 50, totalHeight: 250))
        #expect(stitcher.appendFrame(f3) == .appended(deltaHeight: 60, totalHeight: 310))
        #expect(stitcher.lockedTopHeight == header)
        #expect(stitcher.lockedBottomHeight == footer)

        let stitched = try #require(stitcher.renderStitchedImage())
        #expect(stitched.height == 310)

        // The middle content region [header ..< 310 - footer] should correspond exactly to doc[0 ..< 250].
        for bodyY in [0, 139, 140, 189, 190, 249] {
            let actual = samplePixel(in: stitched, col: 50, row: header + bodyY)
            let idx = (bodyY * width + 50) * 4
            #expect(actual == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
        }
    }

    @Test(
        "Slight upward scrollback does not duplicate content and resumes seamlessly past high-water mark"
    )
    func minorRollbackDoesNotDuplicateSlices() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeDocumentPixels(width: width, height: 600)
        var stitcher = ScrollStitcher()

        let f1 = try sliceFrame(from: doc, docWidth: width, startY: 0, height: frameHeight)
        let f2 = try sliceFrame(from: doc, docWidth: width, startY: 70, height: frameHeight)
        let fUp = try sliceFrame(from: doc, docWidth: width, startY: 40, height: frameHeight)
        let fBack = try sliceFrame(from: doc, docWidth: width, startY: 60, height: frameHeight)
        let fPast = try sliceFrame(from: doc, docWidth: width, startY: 110, height: frameHeight)

        #expect(stitcher.appendFrame(f1) == .initialized(height: 160))
        #expect(stitcher.appendFrame(f2) == .appended(deltaHeight: 70, totalHeight: 230))
        #expect(stitcher.appendFrame(fUp) == .scrolledUp)
        #expect(stitcher.totalHeight == 230)
        #expect(stitcher.appendFrame(fBack) == .scrolledUp)
        #expect(stitcher.totalHeight == 230)
        #expect(stitcher.appendFrame(fPast) == .appended(deltaHeight: 40, totalHeight: 270))
    }

    @Test("Fast scrolling without overlap returns noOverlap and does not pollute the existing tall image")
    func noOverlapReturnsWarningWithoutCorruptingResult() throws {
        let width = 120
        let frameHeight = 160
        let doc1 = makeDocumentPixels(width: width, height: 200, seedOffset: 0)
        let doc2 = makeDocumentPixels(width: width, height: 200, seedOffset: 1000)
        var stitcher = ScrollStitcher()

        let f1 = try sliceFrame(from: doc1, docWidth: width, startY: 0, height: frameHeight)
        let f2 = try sliceFrame(from: doc2, docWidth: width, startY: 0, height: frameHeight)

        #expect(stitcher.appendFrame(f1) == .initialized(height: 160))
        #expect(stitcher.appendFrame(f2) == .noOverlap)
        #expect(stitcher.totalHeight == 160)
        #expect(stitcher.frameCount == 1)
    }

    @Test("Stops safely when the max height limit or total pixel limit is reached")
    func heightAndTotalPixelLimitsAreEnforced() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeDocumentPixels(width: width, height: 600)
        let limits = ScrollStitchLimits(
            maxHeightPixels: 200,
            maxTotalPixels: 100_000,
            minShiftPixels: 4,
            minOverlapFraction: 0.12,
            maxOverlapSearchPixels: 160
        )
        var stitcher = ScrollStitcher(limits: limits)

        let f1 = try sliceFrame(from: doc, docWidth: width, startY: 0, height: frameHeight)
        let f2 = try sliceFrame(from: doc, docWidth: width, startY: 70, height: frameHeight)
        #expect(stitcher.appendFrame(f1) == .initialized(height: 160))
        #expect(stitcher.appendFrame(f2) == .limitReached(totalHeight: 200))
        #expect(stitcher.isLimitReached)
        #expect(stitcher.appendFrame(f2) == .limitReached(totalHeight: 200))

        // Total pixel budget test: 120 * 180 = 21_600 -> effectiveMaxHeight = 180
        let pixelLimits = ScrollStitchLimits(
            maxHeightPixels: 10000,
            maxTotalPixels: width * 180,
            minShiftPixels: 4,
            minOverlapFraction: 0.12,
            maxOverlapSearchPixels: 160
        )
        var pixelStitcher = ScrollStitcher(limits: pixelLimits)
        #expect(pixelStitcher.appendFrame(f1) == .initialized(height: 160))
        #expect(pixelStitcher.appendFrame(f2) == .limitReached(totalHeight: 180))
    }

    @Test("Mismatched widths are rejected and blank frames do not produce false matches")
    func rejectsWidthMismatchAndUniformFrames() throws {
        let doc = makeDocumentPixels(width: 120, height: 300)
        var stitcher = ScrollStitcher()
        let f1 = try sliceFrame(from: doc, docWidth: 120, startY: 0, height: 150)
        let wrongWidth = try makeUniformImage(width: 80, height: 150, value: 200)
        #expect(stitcher.appendFrame(f1) == .initialized(height: 150))
        #expect(stitcher.appendFrame(wrongWidth) == .widthMismatch)

        var blankStitcher = ScrollStitcher()
        let white = try makeUniformImage(width: 100, height: 150, value: 255)
        let lightGray = try makeUniformImage(width: 100, height: 150, value: 245)
        #expect(blankStitcher.appendFrame(white) == .initialized(height: 150))
        #expect(blankStitcher.appendFrame(lightGray) == .noOverlap)
    }

    @Test("Thumbnails scale proportionally and reset clears all state")
    func thumbnailScalingAndReset() throws {
        let doc = makeDocumentPixels(width: 240, height: 600)
        var stitcher = ScrollStitcher()
        let f1 = try sliceFrame(from: doc, docWidth: 240, startY: 0, height: 200)
        let f2 = try sliceFrame(from: doc, docWidth: 240, startY: 80, height: 200)
        _ = stitcher.appendFrame(f1)
        _ = stitcher.appendFrame(f2)

        let thumb = try #require(stitcher.renderThumbnail(maxPixelWidth: 120, maxPixelHeight: 200))
        #expect(thumb.width <= 120)
        #expect(thumb.height <= 200)

        stitcher.reset()
        #expect(stitcher.frameCount == 0)
        #expect(stitcher.totalHeight == 0)
        #expect(stitcher.renderStitchedImage() == nil)
    }
}
