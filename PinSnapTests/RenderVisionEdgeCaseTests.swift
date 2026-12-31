import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct RenderVisionEdgeCaseTests {
    private func makeSplitColorImage(width: Int = 80, height: Int = 80) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0 ..< height {
            for col in 0 ..< width {
                let offset = (row * width + col) * 4
                if col < width / 2 {
                    pixels[offset] = 240
                    pixels[offset + 1] = 20
                    pixels[offset + 2] = 20
                } else {
                    pixels[offset] = 20
                    pixels[offset + 1] = 40
                    pixels[offset + 2] = 240
                }
                pixels[offset + 3] = 255
            }
        }
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        )
        return try #require(context.makeImage())
    }

    private func makeGrayscaleImage(width: Int = 60, height: Int = 60) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for row in 0 ..< height {
            for col in 0 ..< width {
                pixels[row * width + col] = col < width / 2 ? 20 : 230
            }
        }
        let context = try #require(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        )
        return try #require(context.makeImage())
    }

    private func rgbaBytes(of image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: &bytes,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    @Test("C1: Mosaic and Gaussian blur ignore historical low opacity and match 100% opacity output exactly")
    func redactionEffectsIgnoreStaleLowOpacity() throws {
        let base = try makeSplitColorImage()
        let rect = CGRect(x: 10, y: 10, width: 60, height: 60)
        let fullRect = CGRect(x: 0, y: 0, width: 80, height: 80)

        for kind in [AnnotationKind.mosaic(rect: rect), AnnotationKind.blur(rect: rect)] {
            let lowOpacityItem = AnnotationItem(kind: kind, color: .red, lineWidth: 2, opacity: 0.15)
            let fullOpacityItem = AnnotationItem(kind: kind, color: .red, lineWidth: 2, opacity: 1.0)
            let lowOut = try #require(
                RenderEngine.render(
                    image: base,
                    pixelRect: fullRect,
                    screenSize: fullRect.size,
                    annotations: [lowOpacityItem]
                )
            )
            let fullOut = try #require(
                RenderEngine.render(
                    image: base,
                    pixelRect: fullRect,
                    screenSize: fullRect.size,
                    annotations: [fullOpacityItem]
                )
            )
            #expect(try rgbaBytes(of: lowOut) == rgbaBytes(of: fullOut))
        }
    }

    @Test("M4: Magnifier annotations overlapping redacted areas do not reveal original unredacted pixels")
    func magnifierDoesNotLeakRedactedPixels() throws {
        let base = try makeSplitColorImage(width: 100, height: 100)
        let source = CGRect(x: 30, y: 30, width: 20, height: 20)
        let target = CGRect(x: 60, y: 10, width: 30, height: 30)
        let blur = AnnotationItem(
            kind: .blur(rect: CGRect(x: 20, y: 20, width: 40, height: 40)),
            color: .red,
            lineWidth: 2
        )
        let mag = AnnotationItem(
            kind: .magnifier(
                sourceRect: source,
                targetRect: target,
                magnification: 1.5,
                shape: .square,
                showBorder: false,
                showConnector: false
            ),
            color: .red,
            lineWidth: 2
        )
        let fullRect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let withRedaction = try #require(
            RenderEngine.render(image: base, pixelRect: fullRect, screenSize: fullRect.size, annotations: [blur, mag])
        )
        let withoutRedaction = try #require(
            RenderEngine.render(image: base, pixelRect: fullRect, screenSize: fullRect.size, annotations: [mag])
        )
        let redactedBytes = try rgbaBytes(of: withRedaction)
        let rawBytes = try rgbaBytes(of: withoutRedaction)

        var diffPixels = 0
        for row in 65 ..< 85 {
            for col in 65 ..< 85 {
                let offset = (row * 100 + col) * 4
                let deltaR = abs(Int(redactedBytes[offset]) - Int(rawBytes[offset]))
                let deltaB = abs(Int(redactedBytes[offset + 2]) - Int(rawBytes[offset + 2]))
                if deltaR + deltaB > 20 { diffPixels += 1 }
            }
        }
        #expect(diffPixels > 100)
    }

    @Test("L1: Redacting a grayscale source does not fail and tiny crops with export borders do not crash")
    func grayscaleRedactionAndTinyExportBorder() throws {
        let gray = try makeGrayscaleImage()
        let fullRect = CGRect(x: 0, y: 0, width: 60, height: 60)
        let blur = AnnotationItem(
            kind: .blur(rect: CGRect(x: 10, y: 10, width: 40, height: 40)),
            color: .red,
            lineWidth: 2
        )
        let rendered = try #require(
            RenderEngine.render(image: gray, pixelRect: fullRect, screenSize: fullRect.size, annotations: [blur])
        )
        let bytes = try rgbaBytes(of: rendered)
        let rightCenter = (30 * 60 + 44) * 4
        #expect(bytes[rightCenter] > 120)

        let tinyStyled = RenderEngine.render(
            image: gray,
            pixelRect: CGRect(x: 0, y: 0, width: 2, height: 2),
            screenSize: CGSize(width: 20, height: 20),
            annotations: [],
            exportStyle: .cardPreset
        )
        #expect(tinyStyled != nil)
    }

    @Test("M5: 2x Retina thin arrow export heads scale proportionally and match 1x visual proportions")
    func retinaThinArrowScalesProportionally() throws {
        let img1x = try makeSplitColorImage(width: 100, height: 100)
        let img2x = try makeSplitColorImage(width: 200, height: 200)
        let arrow = AnnotationItem(
            kind: .arrow(start: CGPoint(x: 20, y: 50), end: CGPoint(x: 80, y: 50)),
            color: .green,
            lineWidth: 2,
            arrowStyle: .single
        )
        let out1x = try #require(
            RenderEngine.render(
                image: img1x,
                pixelRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                screenSize: CGSize(width: 100, height: 100),
                annotations: [arrow]
            )
        )
        let out2x = try #require(
            RenderEngine.render(
                image: img2x,
                pixelRect: CGRect(x: 0, y: 0, width: 200, height: 200),
                screenSize: CGSize(width: 100, height: 100),
                annotations: [arrow]
            )
        )

        let span1x = try greenVerticalSpan(in: out1x)
        let span2x = try greenVerticalSpan(in: out2x)
        #expect(span1x >= 6)
        #expect(abs(span2x - span1x * 2) <= 2)
    }

    private func greenVerticalSpan(in image: CGImage) throws -> Int {
        let bytes = try rgbaBytes(of: image)
        var minY = image.height
        var maxY = -1
        for row in 0 ..< image.height {
            for col in 0 ..< image.width {
                let offset = (row * image.width + col) * 4
                if bytes[offset + 1] > 180, bytes[offset] < 100 {
                    minY = min(minY, row)
                    maxY = max(maxY, row)
                }
            }
        }
        return max(0, maxY - minY + 1)
    }

    @Test("M6: Dragging left/right handles with 16:9 locked does not violate minSize.height")
    func lockedAspectRatioLeftRightRespectsMinHeight() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let initial = CGRect(x: 200, y: 200, width: 160, height: 90)
        let minSize = CGSize(width: 20, height: 20)

        let resizedLeft = SelectionGeometry.resize(
            rect: initial,
            handle: .left,
            to: CGPoint(x: 500, y: 245),
            in: bounds,
            minSize: minSize,
            aspectRatio: .sixteenNine
        )
        #expect(resizedLeft.height >= minSize.height - 0.01)
        #expect(resizedLeft.width >= minSize.height * (16.0 / 9.0) - 0.01)

        let resizedRight = SelectionGeometry.resize(
            rect: initial,
            handle: .right,
            to: CGPoint(x: 50, y: 245),
            in: bounds,
            minSize: minSize,
            aspectRatio: .sixteenNine
        )
        #expect(resizedRight.height >= minSize.height - 0.01)
        #expect(resizedRight.width >= minSize.height * (16.0 / 9.0) - 0.01)
    }

    @Test("L2: At non-integer 1.8x scale, pixelCropRect does not add 1 pixel due to floating-point ULP")
    func nonIntegerScalePixelCropNoULPOvershoot() {
        let screenSize = CGSize(width: 1680, height: 1050)
        let pixelSize = CGSize(width: 3024, height: 1890)
        let localRect = CGRect(x: 7.0 / 1.8, y: 11.0 / 1.8, width: 100.0 / 1.8, height: 50.0 / 1.8)
        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localRect,
            screenSize: screenSize,
            imagePixelSize: pixelSize
        )
        #expect(crop.width == 100)
        #expect(crop.height == 50)
    }

    @Test(
        "H3: OCR/barcode reading-order sort is a strict weak order and invariant across tolerance-cycle permutations"
    )
    func readingOrderSorterIsDeterministicAcrossCyclePermutations() {
        struct BoxItem: Equatable {
            let id: String
            let box: CGRect
        }
        let itemA = BoxItem(id: "A", box: CGRect(x: 100, y: 15, width: 20, height: 10))
        let itemB = BoxItem(id: "B", box: CGRect(x: 50, y: 11, width: 20, height: 10))
        let itemC = BoxItem(id: "C", box: CGRect(x: 10, y: 7, width: 20, height: 10))

        let permutations = [
            [itemA, itemB, itemC], [itemA, itemC, itemB], [itemB, itemA, itemC],
            [itemB, itemC, itemA], [itemC, itemA, itemB], [itemC, itemB, itemA]
        ]
        let expected = OCRService.sortInReadingOrder(permutations[0], boundingBox: \.box).map(\.id)
        for perm in permutations.dropFirst() {
            let actual = OCRService.sortInReadingOrder(perm, boundingBox: \.box).map(\.id)
            #expect(actual == expected)
        }

        let topRight = BoxItem(id: "TR", box: CGRect(x: 200, y: 80, width: 30, height: 10))
        let topLeft = BoxItem(id: "TL", box: CGRect(x: 10, y: 81, width: 30, height: 10))
        let bottomLeft = BoxItem(id: "BL", box: CGRect(x: 10, y: 20, width: 30, height: 10))
        let ordered = OCRService.sortInReadingOrder([bottomLeft, topRight, topLeft], boundingBox: \.box).map(\.id)
        #expect(ordered == ["TL", "TR", "BL"])
    }

    @Test("L1: BarcodeService.webURL rejects empty-host URLs")
    func barcodeWebURLRejectsEmptyHost() {
        #expect(BarcodeService.webURL(from: ["http://:80/a"]) == nil)
        #expect(BarcodeService.webURL(from: ["https://user@/a"]) == nil)
        #expect(BarcodeService.webURL(from: ["https://example.com/ok"])?.host == "example.com")
    }
}
