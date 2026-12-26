import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct ScrollScrollbarMaskerTests {
    @Test("Narrow band adjacency merging rules reject wide or disjoint bands")
    func bandMergeRules() {
        #expect(!ScrollScrollbarMasker.canMergeBands(360 ..< 370, 385 ..< 395))
        #expect(ScrollScrollbarMasker.canMergeBands(376 ..< 390, 388 ..< 396))
        #expect(!ScrollScrollbarMasker.canMergeBands(350 ..< 375, 376 ..< 396))
    }

    @Test("Floating scrollbar confirmed after 2 frames is backfilled in canvas including first rows")
    func overlayScrollbarAppearingDuringScrollIsMasked() throws {
        let width = 400
        let frameHeight = 240
        let barRange = 376 ..< 392
        let doc = makeMarginDocument(width: width, height: 800)
        var harness = ScrollPipelineHarness()

        let f0 = try unwrapScrollRequired(scrollFrame(doc: doc, width: width, startY: 0, height: frameHeight))
        let f1 = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 60, height: frameHeight,
            barRange: barRange, thumbRows: 170 ..< 230
        ))
        let f2 = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 120, height: frameHeight,
            barRange: barRange, thumbRows: 175 ..< 235
        ))

        #expect(harness.append(f0) == .initialized(height: 240))
        #expect(harness.append(f1) == .appended(deltaHeight: 60, totalHeight: 300))
        #expect(harness.pipeline.canvas?.lockedScrollbarBand == nil)
        #expect(harness.append(f2) == .appended(deltaHeight: 60, totalHeight: 360))
        let band = try unwrapScrollRequired(harness.pipeline.canvas?.lockedScrollbarBand)
        #expect(band.count <= ScrollScrollbarMasker.maxScrollbarWidth)

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        let bytes = readRGBABytes(of: stitched)
        let docBytes = try readRGBABytes(of: unwrapScrollRequired(makeMarginImage(doc: doc, width: width, height: 800)))
        for checkY in [250, 280, 315, 340] {
            for col in 378 ..< 390 {
                #expect(
                    rgbaPixel(bytes, width: width, col: col, row: checkY) ==
                        rgbaPixel(docBytes, width: width, col: col, row: checkY)
                )
            }
        }
        #expect(rgbaPixel(bytes, width: width, col: 80, row: 255) == rgbaPixel(
            docBytes,
            width: width,
            col: 80,
            row: 255
        ))
    }

    @Test("Retina 1600px viewport with 40px short thumb and faint track is masked in BGRA")
    func realisticRetinaViewportShortThumbFaintTrack() throws {
        let width = 800
        let frameHeight = 1600
        let barRange = 772 ..< 788
        let doc = makeMarginDocument(width: width, height: 2200)
        var harness = ScrollPipelineHarness()

        let f0 = try unwrapScrollRequired(scrollFrame(doc: doc, width: width, startY: 0, height: frameHeight))
        let f1 = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 40, height: frameHeight,
            barRange: barRange, thumbRows: 1550 ..< 1590, trackDelta: 9
        ))
        let f2 = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 80, height: frameHeight,
            barRange: barRange, thumbRows: 1555 ..< 1595, trackDelta: 9
        ))
        #expect(harness.append(f0) == .initialized(height: 1600))
        #expect(harness.append(f1) == .appended(deltaHeight: 40, totalHeight: 1640))
        #expect(harness.append(f2) == .appended(deltaHeight: 40, totalHeight: 1680))
        #expect(harness.pipeline.canvas?.lockedScrollbarBand != nil)

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        let bytes = readRGBABytes(of: stitched)
        let docBytes = try readRGBABytes(of: unwrapScrollRequired(makeMarginImage(
            doc: doc,
            width: width,
            height: 2200
        )))
        for checkY in [1615, 1655] {
            #expect(
                rgbaPixel(bytes, width: width, col: 780, row: checkY) ==
                    rgbaPixel(docBytes, width: width, col: 780, row: checkY)
            )
        }
    }

    @Test("Scrollbar present from first frame cleans base in Display P3 after delayed confirmation")
    func delayedConfirmationCleansBaseInP3() throws {
        let width = 320
        let frameHeight = 220
        let barRange = 304 ..< 316
        let p3 = try unwrapScrollRequired(CGColorSpace(name: CGColorSpace.displayP3))
        let doc = makeMarginDocument(width: width, height: 600)
        var harness = ScrollPipelineHarness()

        let f0 = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 0, height: frameHeight,
            barRange: barRange, thumbRows: 40 ..< 110, colorSpace: p3
        ))
        let f1 = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 50, height: frameHeight,
            barRange: barRange, thumbRows: 46 ..< 116, colorSpace: p3
        ))
        let f2 = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 100, height: frameHeight,
            barRange: barRange, thumbRows: 52 ..< 122, colorSpace: p3
        ))
        #expect(harness.append(f0) == .initialized(height: 220))
        #expect(harness.append(f1) == .appended(deltaHeight: 50, totalHeight: 270))
        #expect(harness.pipeline.canvas?.lockedScrollbarBand == nil)
        #expect(harness.append(f2) == .appended(deltaHeight: 50, totalHeight: 320))

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        #expect(stitched.colorSpace?.name == CGColorSpace.displayP3)
        let cleanDoc = try unwrapScrollRequired(makeMarginImage(doc: doc, width: width, height: 600, colorSpace: p3))
        let bytes = readRGBABytes(of: stitched)
        let docBytes = readRGBABytes(of: cleanDoc)
        #expect(
            rgbaPixel(bytes, width: width, col: 310, row: 70) ==
                rgbaPixel(docBytes, width: width, col: 310, row: 70)
        )
    }

    @Test("Single-frame badge and full-width textured right edge never lock band or alter pixels")
    func badgeAndFullWidthEdgeNeverMasked() throws {
        let width = 400
        let frameHeight = 240
        let doc = makeMarginDocument(width: width, height: 600)
        var badgeHarness = ScrollPipelineHarness()
        let f0 = try unwrapScrollRequired(scrollFrame(doc: doc, width: width, startY: 0, height: frameHeight))
        let badgeFrame = try unwrapScrollRequired(scrollFrame(
            doc: doc, width: width, startY: 50, height: frameHeight,
            barRange: 380 ..< 392, thumbRows: 170 ..< 210, trackDelta: 0
        ))
        let f2 = try unwrapScrollRequired(scrollFrame(doc: doc, width: width, startY: 100, height: frameHeight))
        _ = badgeHarness.append(f0)
        _ = badgeHarness.append(badgeFrame)
        _ = badgeHarness.append(f2)
        #expect(badgeHarness.pipeline.canvas?.lockedScrollbarBand == nil)
        let stitchedBadge = try unwrapScrollRequired(badgeHarness.doneAndRender())
        let badgeBytes = readRGBABytes(of: stitchedBadge)
        #expect(rgbaPixel(badgeBytes, width: width, col: 386, row: 245) == ScrollTestPixel(
            red: 110,
            green: 110,
            blue: 115,
            alpha: 255
        ))

        var fullHarness = ScrollPipelineHarness()
        let fullDoc = makeFullWidthTexturedPixels(width: width, height: 600)
        let sliceFirst = try unwrapScrollRequired(makeScrollImage(
            from: Array(fullDoc[(0 * width * 4) ..< (frameHeight * width * 4)]),
            width: width,
            height: frameHeight
        ))
        let sliceSecond = try unwrapScrollRequired(makeScrollImage(
            from: Array(fullDoc[(50 * width * 4) ..< ((50 + frameHeight) * width * 4)]),
            width: width,
            height: frameHeight
        ))
        let sliceThird = try unwrapScrollRequired(makeScrollImage(
            from: Array(fullDoc[(100 * width * 4) ..< ((100 + frameHeight) * width * 4)]),
            width: width,
            height: frameHeight
        ))
        _ = fullHarness.append(sliceFirst)
        #expect(fullHarness.append(sliceSecond) == .appended(deltaHeight: 50, totalHeight: frameHeight + 50))
        #expect(fullHarness.append(sliceThird) == .appended(deltaHeight: 50, totalHeight: frameHeight + 100))
        #expect(fullHarness.pipeline.canvas?.lockedScrollbarBand == nil)
        let fullOut = try unwrapScrollRequired(fullHarness.doneAndRender())
        let outBytes = readRGBABytes(of: fullOut)
        let expectedIdx = (225 * width + 392) * 4
        #expect(rgbaPixel(outBytes, width: width, col: 392, row: 225)?.red == fullDoc[expectedIdx])
    }

    @Test("Wide fixed sidebar (> maxScrollbarWidth) is excluded from alignment and never median-smeared")
    func wideFixedSidebarNeverSmeared() throws {
        let width = 240
        let frameHeight = 200
        let sidebarWidth = 80 // 33% of viewport width, far wider than 10% and 40px scrollbar cap
        let doc = makeScrollDocumentPixels(width: width, height: 700)
        let sidebarPixels = (0 ..< (frameHeight * sidebarWidth)).map { idx -> [UInt8] in
            let row = idx / sidebarWidth
            let col = idx % sidebarWidth
            return [UInt8((row * 3 + col) % 200), 90, 170, 255]
        }.flatMap(\.self)

        func frameWithSidebar(start: Int) throws -> CGImage {
            var body = Array(doc[(start * width * 4) ..< ((start + frameHeight) * width * 4)])
            for row in 0 ..< frameHeight {
                for col in 0 ..< sidebarWidth {
                    let src = (row * sidebarWidth + col) * 4
                    let dst = (row * width + col) * 4
                    body[dst ..< dst + 4] = sidebarPixels[src ..< src + 4]
                }
            }
            return try unwrapScrollRequired(makeScrollImage(from: body, width: width, height: frameHeight))
        }

        var harness = ScrollPipelineHarness()
        let sb0 = try frameWithSidebar(start: 0)
        let sb1 = try frameWithSidebar(start: 55)
        let sb2 = try frameWithSidebar(start: 130)
        #expect(harness.append(sb0) == .initialized(height: frameHeight))
        #expect(harness.append(sb1) == .appended(deltaHeight: 55, totalHeight: 255))
        #expect(harness.append(sb2) == .appended(deltaHeight: 75, totalHeight: 330))
        #expect(harness.pipeline.canvas?.lockedScrollbarBand == nil)

        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        let bytes = readRGBABytes(of: stitched)
        // Sidebar pixels in appended strip come directly from frame rows (untouched, never median-filled).
        for checkRow in [200, 215, 254] {
            let srcRow = 145 + (checkRow - 200)
            let expectedR = UInt8((srcRow * 3 + 20) % 200)
            #expect(rgbaPixel(bytes, width: width, col: 20, row: checkRow)?.red == expectedR)
        }
        let idx = (200 * width + 150) * 4
        #expect(rgbaPixel(bytes, width: width, col: 150, row: 200)?.red == doc[idx])
    }

    private func makeMarginDocument(width: Int, height: Int, rightMargin: Int = 56) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let isDivider = (row % 20) == 0
            let bgR: UInt8 = isDivider ? 210 : (row % 40 < 20 ? 250 : 242)
            let bgG: UInt8 = isDivider ? 212 : (row % 40 < 20 ? 250 : 244)
            let bgB: UInt8 = isDivider ? 218 : (row % 40 < 20 ? 252 : 248)
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                if col < width - rightMargin, (row % 12) < 5 {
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

    private func makeMarginImage(
        doc: [UInt8],
        width: Int,
        height: Int,
        colorSpace: CGColorSpace? = nil
    ) throws -> CGImage {
        try unwrapScrollRequired(makeScrollImage(from: doc, width: width, height: height, colorSpace: colorSpace))
    }

    private func scrollFrame(
        doc: [UInt8],
        width: Int,
        startY: Int,
        height: Int,
        barRange: Range<Int>? = nil,
        thumbRows: Range<Int>? = nil,
        trackDelta: Int = 18,
        colorSpace: CGColorSpace? = nil
    ) throws -> CGImage {
        var frame = Array(doc[(startY * width * 4) ..< ((startY + height) * width * 4)])
        if let barRange, let thumbRows {
            for row in 0 ..< height {
                let isThumb = thumbRows.contains(row)
                for col in barRange {
                    let idx = (row * width + col) * 4
                    if isThumb {
                        frame[idx] = 110
                        frame[idx + 1] = 110
                        frame[idx + 2] = 115
                    } else if trackDelta > 0 {
                        frame[idx] = UInt8(max(0, Int(frame[idx]) - trackDelta))
                        frame[idx + 1] = UInt8(max(0, Int(frame[idx + 1]) - trackDelta))
                        frame[idx + 2] = UInt8(max(0, Int(frame[idx + 2]) - trackDelta))
                    }
                }
            }
        }
        return try unwrapScrollRequired(makeScrollImage(
            from: frame,
            width: width,
            height: height,
            colorSpace: colorSpace
        ))
    }

    private func makeFullWidthTexturedPixels(width: Int, height: Int) -> [UInt8] {
        makeScrollDocumentPixels(width: width, height: height)
    }
}

extension ScrollScrollbarMaskerTests {
    @Test("End-of-scroll thumb over last rows and semi-transparent thumb resolve cleanly on export")
    func endOfScrollAndSemiTransparentThumbFallback() throws {
        let width = 400
        let frameHeight = 200
        let barRange = 376 ..< 390
        let doc = makeMarginDocument(width: width, height: 700)
        let cleanDocBytes = try readRGBABytes(of: unwrapScrollRequired(makeMarginImage(
            doc: doc,
            width: width,
            height: 700
        )))
        var harness = ScrollPipelineHarness()

        func blendedThumbFrame(start: Int, thumbRows: Range<Int>) throws -> CGImage {
            var frame = Array(doc[(start * width * 4) ..< ((start + frameHeight) * width * 4)])
            for row in 0 ..< frameHeight where (0 ..< 700).contains(start + row) {
                for col in barRange {
                    let idx = (row * width + col) * 4
                    if thumbRows.contains(row) {
                        // Semi-transparent gray thumb (50% alpha over underlying background, alpha byte kept 255)
                        frame[idx] = UInt8((Int(frame[idx]) + 90) / 2)
                        frame[idx + 1] = UInt8((Int(frame[idx + 1]) + 90) / 2)
                        frame[idx + 2] = UInt8((Int(frame[idx + 2]) + 95) / 2)
                    }
                }
            }
            return try unwrapScrollRequired(makeScrollImage(from: frame, width: width, height: frameHeight))
        }

        _ = try harness.append(blendedThumbFrame(start: 0, thumbRows: 10 ..< 50))
        let s1 = try harness.append(blendedThumbFrame(start: 40, thumbRows: 40 ..< 80))
        _ = s1
        #expect(try harness.append(blendedThumbFrame(start: 80, thumbRows: 165 ..< 198)) ==
            .appended(deltaHeight: 40, totalHeight: frameHeight + 80))
        let stitched = try unwrapScrollRequired(harness.doneAndRender())
        let out = readRGBABytes(of: stitched)
        // Last rows have thumb coverage; fallback neighbor median must restore clean row background color.
        for row in [stitched.height - 5, stitched.height - 2] {
            for col in 378 ..< 388 {
                let got = rgbaPixel(out, width: width, col: col, row: row)
                let expected = rgbaPixel(cleanDocBytes, width: width, col: col, row: row)
                #expect(got == expected)
            }
        }
    }
}
