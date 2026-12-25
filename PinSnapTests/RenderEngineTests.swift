import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct RenderEngineTests {
    @Test("RenderEngine crops by pixel rectangle and preserves image color space")
    func cropsToPixelRectAndKeepsColorSpace() throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 255, count: 100 * 80 * 4)
        guard let context = CGContext(
            data: &pixels,
            width: 100,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 100 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Unable to create test CGContext")
            return
        }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 10, y: 20, width: 30, height: 40))
        guard let source = context.makeImage() else {
            Issue.record("Unable to generate test image")
            return
        }

        let cropped = try #require(RenderEngine.renderCrop(
            image: source,
            pixelRect: CGRect(x: 10, y: 20, width: 30, height: 40)
        ))
        #expect(cropped.width == 30)
        #expect(cropped.height == 40)
        #expect(cropped.colorSpace?.name == source.colorSpace?.name)
        // Verify the cropped buffer is independent and does not share the full-screen source CGDataProvider.
        let backingByteCount = cropped.dataProvider?.data.map(CFDataGetLength) ?? 0
        let fullByteCount = source.bytesPerRow * source.height
        #expect(backingByteCount > 0)
        #expect(backingByteCount < fullByteCount)

        let partial = try #require(RenderEngine.renderCrop(
            image: source,
            pixelRect: CGRect(x: 90, y: 70, width: 50, height: 50)
        ))
        #expect(partial.width == 10)
        #expect(partial.height == 10)

        #expect(RenderEngine.renderCrop(image: source, pixelRect: .zero) == nil)
    }

    @Test("RenderEngine.render bakes mosaic and preserves output size and color space")
    func renderBakesMosaicAndPreservesExtent() throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: 40 * 40 * 4)
        for row in 0 ..< 40 {
            for col in 0 ..< 40 {
                let idx = (row * 40 + col) * 4
                pixels[idx] = (col + row) % 2 == 0 ? 255 : 0
                pixels[idx + 1] = 0
                pixels[idx + 2] = (col + row) % 2 == 0 ? 0 : 255
                pixels[idx + 3] = 255
            }
        }
        guard let context = CGContext(
            data: &pixels,
            width: 40,
            height: 40,
            bitsPerComponent: 8,
            bytesPerRow: 40 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let source = context.makeImage() else {
            Issue.record("Unable to generate test image")
            return
        }

        let rect = CGRect(x: 4, y: 4, width: 32, height: 32)
        let mosaic = AnnotationItem(kind: .mosaic(rect: rect))
        let rendered = try #require(RenderEngine.render(
            image: source,
            pixelRect: CGRect(x: 0, y: 0, width: 40, height: 40),
            screenSize: CGSize(width: 40, height: 40),
            annotations: [mosaic]
        ))

        #expect(rendered.width == 40)
        #expect(rendered.height == 40)
        #expect(rendered.colorSpace?.name == colorSpace.name)

        // Assert pixels inside the mosaic region actually change (not a no-op).
        let beforeBytes = try #require(source.dataProvider?.data as Data?)
        let afterBytes = try #require(rendered.dataProvider?.data as Data?)
        let centerIdx = (20 * 40 + 20) * 4
        #expect(beforeBytes[centerIdx ..< centerIdx + 3] != afterBytes[centerIdx ..< centerIdx + 3])
    }

    @Test("RenderEngine.render bakes edge Gaussian blur and preserves size")
    func renderBakesEdgeBlurAndPreservesExtent() throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: 40 * 40 * 4)
        for row in 0 ..< 40 {
            for col in 0 ..< 40 {
                let idx = (row * 40 + col) * 4
                pixels[idx] = col < 20 ? 255 : 0
                pixels[idx + 1] = 0
                pixels[idx + 2] = col < 20 ? 0 : 255
                pixels[idx + 3] = 255
            }
        }
        guard let context = CGContext(
            data: &pixels,
            width: 40,
            height: 40,
            bitsPerComponent: 8,
            bytesPerRow: 40 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let source = context.makeImage() else {
            Issue.record("Unable to generate test image")
            return
        }

        let blur = AnnotationItem(kind: .blur(rect: CGRect(x: 0, y: 0, width: 40, height: 40)))
        let rendered = try #require(RenderEngine.render(
            image: source,
            pixelRect: CGRect(x: 0, y: 0, width: 40, height: 40),
            screenSize: CGSize(width: 40, height: 40),
            annotations: [blur]
        ))

        #expect(rendered.width == 40)
        #expect(rendered.height == 40)
        let beforeBytes = try #require(source.dataProvider?.data as Data?)
        let afterBytes = try #require(rendered.dataProvider?.data as Data?)
        #expect(beforeBytes != afterBytes)
    }

    @Test(
        "RenderEngine.renderRotated swaps dimensions on odd rotations, orients pixels, and supports grayscale"
    )
    func renderRotatedQuarterTurns() throws {
        var pixels = [UInt8](repeating: 0, count: 4 * 2 * 4)
        // Set the top-left (row=0, col=0) to pure red
        pixels[0] = 255
        pixels[3] = 255
        guard let context = CGContext(
            data: &pixels,
            width: 4,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 4 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let source = context.makeImage() else {
            Issue.record("Unable to generate test image")
            return
        }

        let rot1 = try #require(RenderEngine.renderRotated(image: source, quarterTurns: 1))
        #expect(rot1.width == 2)
        #expect(rot1.height == 4)
        let rot1Bytes = try #require(rot1.dataProvider?.data as Data?)
        // After 90° clockwise rotation the top-left pixel should be at the top-right (row=0, col=1)
        let topRightIdx = 1 * 4
        #expect(rot1Bytes[topRightIdx] > 200)

        let rot2 = try #require(RenderEngine.renderRotated(image: source, quarterTurns: 2))
        #expect(rot2.width == 4)
        #expect(rot2.height == 2)

        let rot4 = try #require(RenderEngine.renderRotated(image: source, quarterTurns: 4))
        #expect(rot4.width == 4)
        #expect(rot4.height == 2)

        // Grayscale (non-RGB) images should also rotate successfully and not return nil
        var grayPixels = [UInt8](repeating: 180, count: 6 * 3)
        guard let grayCtx = CGContext(
            data: &grayPixels,
            width: 6,
            height: 3,
            bitsPerComponent: 8,
            bytesPerRow: 6,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let grayImage = grayCtx.makeImage() else {
            Issue.record("Unable to generate grayscale test image")
            return
        }
        let grayRotated = try #require(RenderEngine.renderRotated(image: grayImage, quarterTurns: 1))
        #expect(grayRotated.width == 3)
        #expect(grayRotated.height == 6)
    }

    @Test("ExportStyle.cardPreset expands the canvas and keeps corners transparent; default style keeps 1:1 cropping")
    func exportStylePaddingAndTransparency() throws {
        var pixels = [UInt8](repeating: 0, count: 40 * 30 * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = 200
            pixels[index + 1] = 100
            pixels[index + 2] = 50
            pixels[index + 3] = 255
        }
        guard let context = CGContext(
            data: &pixels,
            width: 40,
            height: 30,
            bitsPerComponent: 8,
            bytesPerRow: 40 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let source = context.makeImage() else {
            Issue.record("Unable to generate test image")
            return
        }

        let plain = try #require(RenderEngine.render(
            image: source,
            pixelRect: CGRect(x: 0, y: 0, width: 40, height: 30),
            screenSize: CGSize(width: 40, height: 30),
            annotations: [],
            exportStyle: .none
        ))
        #expect(plain.width == 40)
        #expect(plain.height == 30)

        let style = ExportStyle.cardPreset
        let pad = style.pixelPadding(scale: 2)
        let styled = try #require(RenderEngine.applyExportStyle(to: source, style: style, scale: 2))
        #expect(styled.width == 40 + pad.left + pad.right)
        #expect(styled.height == 30 + pad.top + pad.bottom)

        // The top-leftmost pixel should lie in the transparent shadow expansion area (alpha == 0)
        let bytes = try #require(styled.dataProvider?.data as Data?)
        #expect(bytes[3] == 0)

        // End-to-end verification of render with annotations and ExportStyle.cardPreset
        let step = AnnotationItem(kind: .stepCounter(center: CGPoint(x: 20, y: 15), number: 1, radius: 6))
        let combined = try #require(RenderEngine.render(
            image: source,
            pixelRect: CGRect(x: 0, y: 0, width: 40, height: 30),
            screenSize: CGSize(width: 20, height: 15),
            annotations: [step],
            exportStyle: style
        ))
        #expect(combined.width == 40 + pad.left + pad.right)
        #expect(combined.height == 30 + pad.top + pad.bottom)
        let combinedBytes = try #require(combined.dataProvider?.data as Data?)
        #expect(combinedBytes[3] == 0)
    }

    @Test(
        "RenderEngine renders rounded rectangles, dashed double arrows, text backgrounds, and magnifier annotations"
    )
    func renderStage6Annotations() throws {
        let source = try #require(makeQuadrantTestImage())
        let items: [AnnotationItem] = [
            AnnotationItem(
                kind: .roundedRectangle(rect: CGRect(x: 4, y: 4, width: 30, height: 20), cornerRadius: 6),
                color: .blue,
                lineWidth: 2,
                opacity: 0.7,
                lineStyle: .dashed
            ),
            AnnotationItem(
                kind: .arrow(start: CGPoint(x: 10, y: 30), end: CGPoint(x: 70, y: 30)),
                color: .green,
                lineWidth: 2,
                lineStyle: .dotted,
                arrowStyle: .double
            ),
            AnnotationItem(
                kind: .text(origin: CGPoint(x: 10, y: 10), content: "Hi", fontSize: 12),
                color: .white,
                textStyle: AnnotationTextStyle(backgroundColor: .black, strokeColor: .black, strokeWidth: 2)
            ),
            AnnotationItem(
                kind: .magnifier(
                    sourceRect: CGRect(x: 5, y: 50, width: 20, height: 20),
                    targetRect: CGRect(x: 40, y: 40, width: 36, height: 36),
                    magnification: 2.0,
                    shape: .square,
                    showBorder: true,
                    showConnector: true
                ),
                color: .red
            )
        ]

        let rendered = try #require(RenderEngine.render(
            image: source,
            pixelRect: CGRect(x: 0, y: 0, width: 80, height: 80),
            screenSize: CGSize(width: 80, height: 80),
            annotations: items
        ))
        #expect(rendered.width == 80)
        #expect(rendered.height == 80)
        let bytes = try #require(rendered.dataProvider?.data as Data?)
        let magCenterIdx = (22 * 80 + 58) * 4
        #expect(bytes[magCenterIdx] > 200)
        #expect(bytes[magCenterIdx + 1] < 80)
    }

    @Test("RenderEngine correctly samples magnifier annotations at 2x Retina logical size")
    func renderMagnifierRetina2x() throws {
        let source = try #require(makeQuadrantTestImage())
        let retinaRendered = try #require(RenderEngine.render(
            image: source,
            pixelRect: CGRect(x: 0, y: 0, width: 80, height: 80),
            screenSize: CGSize(width: 40, height: 40),
            annotations: [
                AnnotationItem(
                    kind: .magnifier(
                        sourceRect: CGRect(x: 2, y: 24, width: 12, height: 12),
                        targetRect: CGRect(x: 20, y: 20, width: 18, height: 18),
                        magnification: 1.5,
                        shape: .circle,
                        showBorder: true,
                        showConnector: true
                    ),
                    color: .red
                )
            ]
        ))
        #expect(retinaRendered.width == 80)
        #expect(retinaRendered.height == 80)
        let retinaBytes = try #require(retinaRendered.dataProvider?.data as Data?)
        let retinaMagCenter = (22 * 80 + 58) * 4
        #expect(retinaBytes[retinaMagCenter] > 200)
        #expect(retinaBytes[retinaMagCenter + 1] < 80)
    }
}

private func makeQuadrantTestImage() -> CGImage? {
    var pixels = [UInt8](repeating: 255, count: 80 * 80 * 4)
    for row in 0 ..< 80 {
        for col in 0 ..< 80 {
            let idx = (row * 80 + col) * 4
            let isRedQuadrant = row < 40 && col < 40
            pixels[idx] = isRedQuadrant ? 255 : 240
            pixels[idx + 1] = isRedQuadrant ? 0 : 240
            pixels[idx + 2] = isRedQuadrant ? 0 : 240
            pixels[idx + 3] = 255
        }
    }
    let context = CGContext(
        data: &pixels,
        width: 80,
        height: 80,
        bitsPerComponent: 8,
        bytesPerRow: 80 * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
    return context?.makeImage()
}
