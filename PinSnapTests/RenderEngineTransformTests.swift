import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct RenderEngineTransformTests {
    @Test("RenderEngine.renderTransformed supports horizontal/vertical flips and rotation commutation")
    func renderTransformedFlipAndComposition() throws {
        let source = try makeAsymmetric3x2Image()

        let flipH = try #require(RenderEngine.renderTransformed(
            image: source,
            orientation: PinOrientation(isFlippedHorizontal: true)
        ))
        #expect(flipH.width == 3 && flipH.height == 2)
        let flipHBytes = try #require(flipH.dataProvider?.data as Data?)
        #expect(flipHBytes[0] < 10 && flipHBytes[2] > 240)

        let flipV = try #require(RenderEngine.renderTransformed(
            image: source,
            orientation: PinOrientation(isFlippedVertical: true)
        ))
        let flipVBytes = try #require(flipV.dataProvider?.data as Data?)
        #expect(flipVBytes[0] > 240 && flipVBytes[1] > 240 && flipVBytes[2] < 10)

        let flipThenRotate = try #require(RenderEngine.renderTransformed(
            image: source,
            orientation: PinOrientation.identity.flippedHorizontally().rotated(by: 1)
        ))
        let rotateThenFlip = try #require(RenderEngine.renderTransformed(
            image: source,
            orientation: PinOrientation.identity.rotated(by: 1).flippedVertically()
        ))
        #expect(flipThenRotate.width == 2 && flipThenRotate.height == 3)
        #expect(try #require(flipThenRotate.dataProvider?.data as Data?) ==
            #require(rotateThenFlip.dataProvider?.data as Data?))
    }

    @Test("RenderEngine.renderTransformed outputs correct dimensions for all 8 combinations")
    func renderTransformedAllCombinations() throws {
        let source = try makeAsymmetric3x2Image()
        for turns in 0 ..< 4 {
            for flipHFlag in [false, true] {
                for flipVFlag in [false, true] {
                    let orient = PinOrientation(
                        quarterTurns: turns,
                        isFlippedHorizontal: flipHFlag,
                        isFlippedVertical: flipVFlag
                    )
                    let out = try #require(RenderEngine.renderTransformed(image: source, orientation: orient))
                    #expect(out.width == (orient.swapsDimensions ? 2 : 3))
                    #expect(out.height == (orient.swapsDimensions ? 3 : 2))
                }
            }
        }
    }

    @Test("RenderEngine correctly renders lines, translucent highlighters, and filled shapes")
    func renderLineHighlighterAndFilledShapes() throws {
        let source = try makeWhite80x80Image()
        let items: [AnnotationItem] = [
            AnnotationItem(
                kind: .rectangle(rect: CGRect(x: 10, y: 10, width: 20, height: 20)),
                color: .blue,
                opacity: 0.8,
                isFilled: true
            ),
            AnnotationItem(
                kind: .line(start: CGPoint(x: 45, y: 60), end: CGPoint(x: 75, y: 60)),
                color: .green,
                lineWidth: 4,
                lineStyle: .dashed
            ),
            AnnotationItem(
                kind: .highlighter(points: [CGPoint(x: 45, y: 20), CGPoint(x: 75, y: 20)]),
                color: .yellow,
                lineWidth: 4,
                opacity: 0.5
            )
        ]
        let rendered = try #require(RenderEngine.render(
            image: source,
            pixelRect: CGRect(x: 0, y: 0, width: 80, height: 80),
            screenSize: CGSize(width: 80, height: 80),
            annotations: items
        ))
        let bytes = try #require(rendered.dataProvider?.data as Data?)
        let rectCenter = (59 * 80 + 20) * 4
        #expect(bytes[rectCenter + 2] > bytes[rectCenter] + 100)
        let hiCenter = (59 * 80 + 60) * 4
        #expect(bytes[hiCenter] > 200 && bytes[hiCenter + 1] > 200 && bytes[hiCenter + 2] < 160)
    }

    private func makeAsymmetric3x2Image() throws -> CGImage {
        var pixels: [UInt8] = [
            255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255,
            255, 255, 0, 255, 0, 255, 255, 255, 255, 0, 255, 255
        ]
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: 3,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 12,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    private func makeWhite80x80Image() throws -> CGImage {
        var pixels = [UInt8](repeating: 240, count: 80 * 80 * 4)
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: 80,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 80 * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }
}
