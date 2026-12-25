import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct ScrollStitcherEdgeTests {
    private struct RGBPixel: Equatable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
    }

    private func makeDocumentPixels(width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let band = (row / 10) % 7
            let isLineRow = (row % 12) < 5
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                if isLineRow {
                    let wave = ((col * (3 + band) + row * 17) ^ (row * 31)) & 0xFF
                    pixels[idx] = UInt8((wave + row * 5 + band * 29) & 0xFF)
                    pixels[idx + 1] = UInt8((wave + row * 11 + col * 3) & 0xFF)
                    pixels[idx + 2] = UInt8((wave + row * 19 + band * 47) & 0xFF)
                    pixels[idx + 3] = 255
                } else {
                    let tint = UInt8(220 + ((row + col / 8) % 30))
                    pixels[idx] = tint
                    pixels[idx + 1] = UInt8(215 + ((row * 3 + col / 6) % 35))
                    pixels[idx + 2] = UInt8(210 + ((row * 7 + col / 10) % 40))
                    pixels[idx + 3] = 255
                }
            }
        }
        return pixels
    }

    private func makeImage(
        from pixels: [UInt8],
        width: Int,
        height: Int,
        colorSpace: CGColorSpace? = nil
    ) throws -> CGImage {
        var copy = pixels
        let space = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &copy,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: bitmapInfo
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return image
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
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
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

    @Test("Realistic short fixed headers/footers (3.75% each) are not swallowed and duplicated by full-frame matching")
    func realisticNarrowStickyBarsAreDetectedAndNotDuplicated() throws {
        let width = 200
        let frameHeight = 1600
        let header = 60
        let footer = 60
        let doc = makeDocumentPixels(width: width, height: 2400)
        var stitcher = ScrollStitcher()

        let makeSticky: (Int) throws -> CGImage = { startY in
            try sliceFrame(
                from: doc,
                docWidth: width,
                startY: startY,
                height: frameHeight,
                fixedHeader: header,
                fixedFooter: footer
            )
        }
        #expect(try stitcher.appendFrame(makeSticky(0)) == .initialized(height: 1600))
        #expect(try stitcher.appendFrame(makeSticky(100)) == .appended(deltaHeight: 100, totalHeight: 1700))
        #expect(try stitcher.appendFrame(makeSticky(215)) == .appended(deltaHeight: 115, totalHeight: 1815))
        #expect(try stitcher.appendFrame(makeSticky(310)) == .appended(deltaHeight: 95, totalHeight: 1910))
        #expect(stitcher.lockedTopHeight == header)
        #expect(stitcher.lockedBottomHeight == footer)

        let stitched = try #require(stitcher.renderStitchedImage())
        #expect(stitched.height == 1910)
        let bodyEnd = 1910 - footer
        for bodyY in [0, 1479, 1480, 1579, 1580, bodyEnd - header - 1] {
            let actual = samplePixel(in: stitched, col: 60, row: header + bodyY)
            let idx = (bodyY * width + 60) * 4
            #expect(actual == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
        }
    }

    @Test(
        "Slow 2px and 3px micro-scrolls do not report noOverlap and stitch exactly once accumulated shift hits 4px"
    )
    func tinySlowShiftsDeferWithoutFalseNoOverlap() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeDocumentPixels(width: width, height: 400)
        var stitcher = ScrollStitcher()

        #expect(try stitcher
            .appendFrame(sliceFrame(from: doc, docWidth: width, startY: 0, height: frameHeight)) ==
            .initialized(height: 160))
        #expect(try stitcher
            .appendFrame(sliceFrame(from: doc, docWidth: width, startY: 2, height: frameHeight)) == .unchanged)
        #expect(try stitcher
            .appendFrame(sliceFrame(from: doc, docWidth: width, startY: 3, height: frameHeight)) == .unchanged)
        #expect(try stitcher
            .appendFrame(sliceFrame(from: doc, docWidth: width, startY: 4, height: frameHeight)) == .appended(
                deltaHeight: 4,
                totalHeight: 164
            ))

        let stitched = try #require(stitcher.renderStitchedImage())
        let actual = samplePixel(in: stitched, col: 40, row: 163)
        let idx = (163 * width + 40) * 4
        #expect(actual == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
    }

    @Test(
        "Seam pixels match exactly after scrollback, Display P3 is preserved, and mismatched-height frames are rejected"
    )
    func rollbackSeamPixelsColorSpaceAndHeightMismatch() throws {
        let width = 120
        let frameHeight = 160
        let doc = makeDocumentPixels(width: width, height: 600)
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let p3Doc = try makeImage(from: doc, width: width, height: 600, colorSpace: p3)
        let cropP3: (Int, Int) throws -> CGImage = { startY, height in
            try #require(p3Doc.cropping(to: CGRect(x: 0, y: startY, width: width, height: height)))
        }

        var stitcher = ScrollStitcher()
        #expect(try stitcher.appendFrame(cropP3(0, frameHeight)) == .initialized(height: 160))
        #expect(try stitcher.appendFrame(cropP3(70, frameHeight)) == .appended(deltaHeight: 70, totalHeight: 230))
        #expect(try stitcher.appendFrame(cropP3(45, frameHeight)) == .scrolledUp)
        #expect(try stitcher.appendFrame(cropP3(115, frameHeight - 20)) == .invalidFrame)
        #expect(try stitcher.appendFrame(cropP3(115, frameHeight)) == .appended(deltaHeight: 45, totalHeight: 275))

        let stitched = try #require(stitcher.renderStitchedImage())
        #expect(stitched.colorSpace?.name == CGColorSpace.displayP3)
        #expect(stitched.height == 275)
        for checkY in [229, 230, 274] {
            #expect(samplePixel(in: stitched, col: 45, row: checkY) == samplePixel(in: p3Doc, col: 45, row: checkY))
        }
    }

    @Test("Pixel accuracy is maintained with right scrollbar movement and after merging more than 24 slices")
    func scrollbarMotionAndSliceCoalescing() throws {
        let width = 200
        let frameHeight = 120
        let doc = makeDocumentPixels(width: width, height: 1200)
        var stitcher = ScrollStitcher()

        let makeWithThumb: (Int, Int) throws -> CGImage = { startY, thumbY in
            var frame = Array(doc[(startY * width * 4) ..< ((startY + frameHeight) * width * 4)])
            for row in 0 ..< frameHeight {
                let isThumb = row >= thumbY && row < thumbY + 20
                for col in (width - 10) ..< width {
                    let idx = (row * width + col) * 4
                    let val: UInt8 = isThumb ? 40 : 240
                    frame[idx] = val
                    frame[idx + 1] = val
                    frame[idx + 2] = val
                    frame[idx + 3] = 255
                }
            }
            return try makeImage(from: frame, width: width, height: frameHeight)
        }

        _ = try stitcher.appendFrame(makeWithThumb(0, 5))
        var offset = 0
        for step in 1 ... 28 {
            offset += 25
            let status = try stitcher.appendFrame(makeWithThumb(offset, (step * 3) % 90))
            #expect(status == .appended(deltaHeight: 25, totalHeight: frameHeight + offset))
        }
        let stitched = try #require(stitcher.renderStitchedImage())
        #expect(stitched.height == frameHeight + offset)
        let checkY = stitched.height - 15
        let actual = samplePixel(in: stitched, col: 50, row: checkY)
        let idx = (checkY * width + 50) * 4
        #expect(actual == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
    }

    @Test("Local footer changes (hover/badge) do not shrink the locked height or lose scrolled body content")
    func partialFooterChangePreservesLockedBottomAndBodySeam() throws {
        let width = 160
        let frameHeight = 400
        let header = 40
        let footer = 40
        let doc = makeDocumentPixels(width: width, height: 900)
        var stitcher = ScrollStitcher()

        let makeFrame: (Int, Bool) throws -> CGImage = { startY, modifyFooter in
            let base = try sliceFrame(
                from: doc,
                docWidth: width,
                startY: startY,
                height: frameHeight,
                fixedHeader: header,
                fixedFooter: footer
            )
            return modifyFooter ? try paintFooterBanner(on: base, footerHeight: footer) : base
        }

        #expect(try stitcher.appendFrame(makeFrame(0, false)) == .initialized(height: 400))
        #expect(try stitcher.appendFrame(makeFrame(60, false)) == .appended(deltaHeight: 60, totalHeight: 460))
        #expect(stitcher.lockedBottomHeight == footer)
        #expect(try stitcher.appendFrame(makeFrame(130, true)) == .appended(deltaHeight: 70, totalHeight: 530))
        #expect(stitcher.lockedBottomHeight == footer)

        let stitched = try #require(stitcher.renderStitchedImage())
        let checkBodyY = 445
        let actual = samplePixel(in: stitched, col: 50, row: header + checkBodyY)
        let idx = (checkBodyY * width + 50) * 4
        #expect(actual == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
    }

    private func paintFooterBanner(on base: CGImage, footerHeight: Int) throws -> CGImage {
        let width = base.width
        let height = base.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        for row in (height - footerHeight) ..< (height - footerHeight + 20) {
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                pixels[idx] = 250
                pixels[idx + 1] = 200
                pixels[idx + 2] = 40
                pixels[idx + 3] = 255
            }
        }
        return try #require(ctx.makeImage())
    }
}
