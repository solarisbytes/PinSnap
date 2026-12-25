import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct RenderEngineCropTests {
    @Test("Exporting annotations cropped at a non-zero origin matches cropping after full-canvas composition")
    func croppedAnnotationRenderMatchesReferenceWithoutFullCanvas() throws {
        let (source, colorSpace) = try makeSourceImage(width: 140, height: 110)
        let screenSize = CGSize(width: 140, height: 110)
        let cropRect = CGRect(x: 23, y: 19, width: 72, height: 61)
        let annotations = makeAnnotations()

        let direct = try #require(RenderEngine.render(
            image: source,
            pixelRect: cropRect,
            screenSize: screenSize,
            annotations: annotations
        ))
        let expected = try renderFullCanvasThenCrop(
            image: source,
            colorSpace: colorSpace,
            screenSize: screenSize,
            cropRect: cropRect,
            annotations: annotations
        )

        #expect(direct.width == expected.width)
        #expect(direct.height == expected.height)
        let directBytes = try #require(direct.dataProvider?.data as Data?)
        let expectedBytes = try #require(expected.dataProvider?.data as Data?)
        let diffCount = zip(directBytes, expectedBytes).filter { $0 != $1 }.count
        #expect(
            directBytes == expectedBytes,
            "pixel byte diffs: \(diffCount), sizes: \(directBytes.count) / \(expectedBytes.count)"
        )
    }

    private func makeSourceImage(width: Int, height: Int) throws -> (CGImage, CGColorSpace) {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let pixel = index / 4
            pixels[index] = UInt8(pixel % 251)
            pixels[index + 1] = UInt8((pixel / 7) % 251)
            pixels[index + 2] = 80
        }
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try (#require(context.makeImage()), colorSpace)
    }

    private func makeAnnotations() -> [AnnotationItem] {
        [
            AnnotationItem(
                kind: .rectangle(rect: CGRect(x: 35, y: 30, width: 40, height: 35)),
                color: .green,
                lineWidth: 5
            ),
            AnnotationItem(kind: .mosaic(rect: CGRect(x: 45, y: 35, width: 30, height: 25))),
            AnnotationItem(
                kind: .magnifier(
                    sourceRect: CGRect(x: 30, y: 25, width: 20, height: 18),
                    targetRect: CGRect(x: 62, y: 48, width: 40, height: 32),
                    magnification: 2,
                    shape: .circle,
                    showBorder: true,
                    showConnector: true
                ),
                color: .red
            )
        ]
    }

    private func renderFullCanvasThenCrop(
        image: CGImage,
        colorSpace: CGColorSpace,
        screenSize: CGSize,
        cropRect: CGRect,
        annotations: [AnnotationItem]
    ) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.draw(image, in: CGRect(origin: .zero, size: screenSize))
        AnnotationRenderer.drawAnnotations(
            annotations,
            in: context,
            baseImage: image,
            screenSize: screenSize
        )
        let fullComposite = try #require(context.makeImage())
        return try #require(RenderEngine.renderCrop(image: fullComposite, pixelRect: cropRect))
    }
}
