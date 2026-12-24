import CoreGraphics
@testable import PinSnap
import Testing

struct ColorConversionTests {
    @Test("parseHex 支持 #RGB、#RRGGBB 与 #RRGGBBAA 并拒绝非法输入")
    func parseHexFormats() throws {
        let short = try #require(ColorConversion.parseHex("#f0a"))
        #expect(short.hex == "#FF00AA")
        #expect(short.color.rgbBytes == RGBBytes(red: 255, green: 0, blue: 170))

        let full = try #require(ColorConversion.parseHex("  #1a2b3c \n"))
        #expect(full.hex == "#1A2B3C")
        #expect(full.color.rgbBytes == RGBBytes(red: 0x1A, green: 0x2B, blue: 0x3C))

        let alpha = try #require(ColorConversion.parseHex("#11223380"))
        #expect(alpha.hex == "#11223380")
        #expect(abs(alpha.color.alpha - (128.0 / 255.0)) < 0.01)

        #expect(ColorConversion.parseHex("FF0000") == nil)
        #expect(ColorConversion.parseHex("#12345") == nil)
        #expect(ColorConversion.parseHex("#ZZZZZZ") == nil)
        #expect(ColorConversion.parseHex("") == nil)
        #expect(ColorConversion.parseHex("hello world") == nil)
    }

    @Test("sRGBPixelColor 将 Display P3 像素转换到统一 sRGB")
    func convertsDisplayP3ToSRGB() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: p3,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("无法创建测试 CGContext")
            return
        }
        context.setFillColor(red: 0.2, green: 0.8, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        guard let image = context.makeImage() else {
            Issue.record("无法生成测试图像")
            return
        }
        let sampled = try #require(ColorConversion.sRGBPixelColor(in: image, x: 2, y: 2))
        // Display P3 (0.2, 0.8, 0.4) 在 sRGB 中通道值明显不同于原始字节 (51, 204, 102)
        #expect(sampled.rgbBytes != RGBBytes(red: 51, green: 204, blue: 102))
        #expect(sampled.rgbBytes.green > sampled.rgbBytes.red)
    }

    @Test("contrastingTextColor 使用线性化亮度且半透明按白底合成")
    func contrastSelection() {
        #expect(SRGBColor.white.relativeLuminance > 0.179)
        #expect(SRGBColor.black.relativeLuminance < 0.179)
        let transparentBlack = SRGBColor(red: 0, green: 0, blue: 0, alpha: 0)
        #expect(transparentBlack.relativeLuminance > 0.9)
        #expect(ColorConversion.parseHex("#" + String(repeating: "A", count: 1000)) == nil)
    }
}
