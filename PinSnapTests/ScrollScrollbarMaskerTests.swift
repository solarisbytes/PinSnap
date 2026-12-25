import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct ScrollScrollbarMaskerTests {
    private struct RGBPixel: Equatable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
    }

    private func makeDocumentWithRightMargin(width: Int, height: Int, rightMargin: Int = 56) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            // Draw a full-width horizontal divider every 20 rows to verify backfill preserves row background/divider
            // colors.
            let isDivider = (row % 20) == 0
            let bgR: UInt8 = isDivider ? 210 : (row % 40 < 20 ? 250 : 242)
            let bgG: UInt8 = isDivider ? 212 : (row % 40 < 20 ? 250 : 244)
            let bgB: UInt8 = isDivider ? 218 : (row % 40 < 20 ? 252 : 248)
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                let inContent = col < width - rightMargin
                if inContent, (row % 12) < 5 {
                    let band = (row / 10) % 7
                    let wave = ((col * (3 + band) + row * 17) ^ (row * 31)) & 0xFF
                    pixels[idx] = UInt8((wave + row * 5 + band * 29) & 0xFF)
                    pixels[idx + 1] = UInt8((wave + row * 11 + col * 3) & 0xFF)
                    pixels[idx + 2] = UInt8((wave + row * 19 + band * 47) & 0xFF)
                } else {
                    pixels[idx] = bgR
                    pixels[idx + 1] = bgG
                    pixels[idx + 2] = bgB
                }
                pixels[idx + 3] = 255
            }
        }
        return pixels
    }

    private func makeFullWidthTexturedDocument(width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let band = (row / 10) % 7
            let isLine = (row % 12) < 5
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                if isLine {
                    let wave = ((col * (3 + band) + row * 17) ^ (row * 31)) & 0xFF
                    pixels[idx] = UInt8((wave + row * 5 + band * 29) & 0xFF)
                    pixels[idx + 1] = UInt8((wave + row * 11 + col * 3) & 0xFF)
                    pixels[idx + 2] = UInt8((wave + row * 19 + band * 47) & 0xFF)
                } else {
                    pixels[idx] = UInt8(220 + ((row + col / 8) % 30))
                    pixels[idx + 1] = UInt8(215 + ((row * 3 + col / 6) % 35))
                    pixels[idx + 2] = UInt8(210 + ((row * 7 + col / 10) % 40))
                }
                pixels[idx + 3] = 255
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
        guard let ctx = CGContext(
            data: &copy,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: bitmapInfo
        ), let img = ctx.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return img
    }

    private func sliceFrame(
        from doc: [UInt8],
        width: Int,
        startY: Int,
        height: Int,
        scrollbarXRange: Range<Int>? = nil,
        thumbYRange: Range<Int>? = nil,
        trackDelta: Int = 18,
        colorSpace: CGColorSpace? = nil
    ) throws -> CGImage {
        var frame = Array(doc[(startY * width * 4) ..< ((startY + height) * width * 4)])
        if let scrollbarXRange, let thumbYRange {
            for row in 0 ..< height {
                let isThumb = thumbYRange.contains(row)
                for col in scrollbarXRange {
                    let idx = (row * width + col) * 4
                    if isThumb {
                        frame[idx] = 110
                        frame[idx + 1] = 110
                        frame[idx + 2] = 115
                        frame[idx + 3] = 255
                    } else if trackDelta > 0 {
                        frame[idx] = UInt8(max(0, Int(frame[idx]) - trackDelta))
                        frame[idx + 1] = UInt8(max(0, Int(frame[idx + 1]) - trackDelta))
                        frame[idx + 2] = UInt8(max(0, Int(frame[idx + 2]) - trackDelta))
                        frame[idx + 3] = 255
                    }
                }
            }
        }
        return try makeImage(from: frame, width: width, height: height, colorSpace: colorSpace)
    }

    private func samplePixel(in image: CGImage, col: Int, row: Int) -> RGBPixel {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 0, count: 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: space,
            bitmapInfo: bitmapInfo
        ) else {
            return RGBPixel(red: 0, green: 0, blue: 0)
        }
        ctx.draw(image, in: CGRect(x: -col, y: -(image.height - 1 - row), width: image.width, height: image.height))
        return RGBPixel(red: pixel[0], green: pixel[1], blue: pixel[2])
    }

    @Test(
        "Floating scrollbar during scrolling is confirmed after 2 frames and backfilled (including first slice)"
    )
    func overlayScrollbarAppearingDuringScrollIsMasked() throws {
        let width = 400
        let frameHeight = 240
        let barRange = 376 ..< 392
        let doc = makeDocumentWithRightMargin(width: width, height: 800)
        var stitcher = ScrollStitcher()

        let f0 = try sliceFrame(from: doc, width: width, startY: 0, height: frameHeight)
        let f1 = try sliceFrame(
            from: doc, width: width, startY: 60, height: frameHeight,
            scrollbarXRange: barRange, thumbYRange: 170 ..< 230
        )
        let f2 = try sliceFrame(
            from: doc, width: width, startY: 120, height: frameHeight,
            scrollbarXRange: barRange, thumbYRange: 175 ..< 235
        )

        #expect(stitcher.appendFrame(f0) == .initialized(height: 240))
        #expect(stitcher.appendFrame(f1) == .appended(deltaHeight: 60, totalHeight: 300))
        #expect(stitcher.lockedScrollbarBand == nil)
        #expect(stitcher.appendFrame(f2) == .appended(deltaHeight: 60, totalHeight: 360))
        #expect(stitcher.lockedScrollbarBand != nil)

        let stitched = try #require(stitcher.renderStitchedImage())
        for checkY in [250, 280, 315, 340] {
            let maskedPixel = samplePixel(in: stitched, col: 384, row: checkY)
            let idx = (checkY * width + 384) * 4
            #expect(maskedPixel == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
        }
        let bodyPixel = samplePixel(in: stitched, col: 80, row: 255)
        let bodyIdx = (255 * width + 80) * 4
        #expect(bodyPixel == RGBPixel(red: doc[bodyIdx], green: doc[bodyIdx + 1], blue: doc[bodyIdx + 2]))
    }

    @Test(
        "2x Retina 1600px viewport, 40px step, 40px thumb, low-contrast track still detects and backfills"
    )
    func realisticRetinaViewportWithShortThumbAndFaintTrackIsMasked() throws {
        let width = 800
        let frameHeight = 1600
        let barRange = 772 ..< 788
        let doc = makeDocumentWithRightMargin(width: width, height: 2200)
        var stitcher = ScrollStitcher()

        let f0 = try sliceFrame(from: doc, width: width, startY: 0, height: frameHeight)
        let f1 = try sliceFrame(
            from: doc, width: width, startY: 40, height: frameHeight,
            scrollbarXRange: barRange, thumbYRange: 1550 ..< 1590, trackDelta: 9
        )
        let f2 = try sliceFrame(
            from: doc, width: width, startY: 80, height: frameHeight,
            scrollbarXRange: barRange, thumbYRange: 1555 ..< 1595, trackDelta: 9
        )

        #expect(stitcher.appendFrame(f0) == .initialized(height: 1600))
        #expect(stitcher.appendFrame(f1) == .appended(deltaHeight: 40, totalHeight: 1640))
        #expect(stitcher.appendFrame(f2) == .appended(deltaHeight: 40, totalHeight: 1680))
        #expect(stitcher.lockedScrollbarBand != nil)

        let stitched = try #require(stitcher.renderStitchedImage())
        for checkY in [1615, 1655] {
            let maskedPixel = samplePixel(in: stitched, col: 780, row: checkY)
            let idx = (checkY * width + 780) * 4
            #expect(maskedPixel == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
        }
    }

    @Test(
        "Scrollbar from first frame confirmed later clears first frame and early slices, preserving P3"
    )
    func delayedConfirmationRetroactivelyMasksBaseAndEarlySliceInP3() throws {
        let width = 320
        let frameHeight = 220
        let barRange = 304 ..< 316
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let doc = makeDocumentWithRightMargin(width: width, height: 600)
        var stitcher = ScrollStitcher()

        let f0 = try sliceFrame(
            from: doc, width: width, startY: 0, height: frameHeight,
            scrollbarXRange: barRange, thumbYRange: 40 ..< 110, colorSpace: p3
        )
        let f1 = try sliceFrame(
            from: doc, width: width, startY: 50, height: frameHeight,
            scrollbarXRange: barRange, thumbYRange: 46 ..< 116, colorSpace: p3
        )
        let f2 = try sliceFrame(
            from: doc, width: width, startY: 100, height: frameHeight,
            scrollbarXRange: barRange, thumbYRange: 52 ..< 122, colorSpace: p3
        )

        #expect(stitcher.appendFrame(f0) == .initialized(height: 220))
        #expect(stitcher.appendFrame(f1) == .appended(deltaHeight: 50, totalHeight: 270))
        #expect(stitcher.lockedScrollbarBand == nil)
        #expect(stitcher.appendFrame(f2) == .appended(deltaHeight: 50, totalHeight: 320))
        #expect(stitcher.lockedScrollbarBand != nil)

        let stitched = try #require(stitcher.renderStitchedImage())
        #expect(stitched.colorSpace?.name == CGColorSpace.displayP3)
        let baseThumbArea = samplePixel(in: stitched, col: 310, row: 70)
        let idx = (70 * width + 310) * 4
        #expect(baseThumbArea == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
    }

    @Test(
        "Single-frame right badge does not lock mask and keeps 100% pixels; non-contiguous double bands are not merged"
    )
    func singleFrameBadgeDoesNotLockAndDisjointBandsDoNotMerge() throws {
        let width = 400
        let frameHeight = 240
        let doc = makeDocumentWithRightMargin(width: width, height: 600)
        var stitcher = ScrollStitcher()

        let f0 = try sliceFrame(from: doc, width: width, startY: 0, height: frameHeight)
        let f1WithBadge = try sliceFrame(
            from: doc, width: width, startY: 50, height: frameHeight,
            scrollbarXRange: 380 ..< 392, thumbYRange: 170 ..< 210, trackDelta: 0
        )
        let f2Clean = try sliceFrame(from: doc, width: width, startY: 100, height: frameHeight)

        #expect(stitcher.appendFrame(f0) == .initialized(height: 240))
        #expect(stitcher.appendFrame(f1WithBadge) == .appended(deltaHeight: 50, totalHeight: 290))
        #expect(stitcher.lockedScrollbarBand == nil)
        #expect(stitcher.appendFrame(f2Clean) == .appended(deltaHeight: 50, totalHeight: 340))
        #expect(stitcher.lockedScrollbarBand == nil)

        let stitched = try #require(stitcher.renderStitchedImage())
        let badgePixel = samplePixel(in: stitched, col: 386, row: 245)
        #expect(badgePixel == RGBPixel(red: 110, green: 110, blue: 115))

        #expect(!ScrollScrollbarMasker.canMergeBands(360 ..< 370, 385 ..< 395))
        #expect(ScrollScrollbarMasker.canMergeBands(376 ..< 390, 388 ..< 396))
        #expect(!ScrollScrollbarMasker.canMergeBands(350 ..< 375, 376 ..< 396))
    }

    @Test("No scrollbar and body content flush to the right edge does not falsely trigger masking")
    func fullWidthContentWithoutScrollbarIsNeverMasked() throws {
        let width = 400
        let frameHeight = 200
        let doc = makeFullWidthTexturedDocument(width: width, height: 600)
        var stitcher = ScrollStitcher()

        let f0 = try sliceFrame(from: doc, width: width, startY: 0, height: frameHeight)
        let f1 = try sliceFrame(from: doc, width: width, startY: 50, height: frameHeight)
        let f2 = try sliceFrame(from: doc, width: width, startY: 100, height: frameHeight)

        #expect(stitcher.appendFrame(f0) == .initialized(height: 200))
        #expect(stitcher.appendFrame(f1) == .appended(deltaHeight: 50, totalHeight: 250))
        #expect(stitcher.appendFrame(f2) == .appended(deltaHeight: 50, totalHeight: 300))
        #expect(stitcher.lockedScrollbarBand == nil)

        let stitched = try #require(stitcher.renderStitchedImage())
        let rightEdgePixel = samplePixel(in: stitched, col: 392, row: 225)
        let idx = (225 * width + 392) * 4
        #expect(rightEdgePixel == RGBPixel(red: doc[idx], green: doc[idx + 1], blue: doc[idx + 2]))
    }
}
