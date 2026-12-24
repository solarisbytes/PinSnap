import CoreGraphics
@testable import PinSnap
import Testing

struct RenderEngineTests {
    @Test("RenderEngine 按像素矩形裁剪并保留图像色彩空间")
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
            Issue.record("无法创建测试 CGContext")
            return
        }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 10, y: 20, width: 30, height: 40))
        guard let source = context.makeImage() else {
            Issue.record("无法生成测试图像")
            return
        }

        let cropped = try #require(RenderEngine.renderCrop(
            image: source,
            pixelRect: CGRect(x: 10, y: 20, width: 30, height: 40)
        ))
        #expect(cropped.width == 30)
        #expect(cropped.height == 40)
        #expect(cropped.colorSpace?.name == source.colorSpace?.name)

        let partial = try #require(RenderEngine.renderCrop(
            image: source,
            pixelRect: CGRect(x: 90, y: 70, width: 50, height: 50)
        ))
        #expect(partial.width == 10)
        #expect(partial.height == 10)

        #expect(RenderEngine.renderCrop(image: source, pixelRect: .zero) == nil)
    }
}
