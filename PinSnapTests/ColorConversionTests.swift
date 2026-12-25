import CoreGraphics
@testable import PinSnap
import Testing

struct ColorConversionTests {
    @Test("parseHex supports #RGB, #RRGGBB, and #RRGGBBAA and rejects invalid input")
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

    @Test("sRGBPixelColor converts Display P3 pixels to unified sRGB")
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
            Issue.record("Unable to create test CGContext")
            return
        }
        context.setFillColor(red: 0.2, green: 0.8, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        guard let image = context.makeImage() else {
            Issue.record("Unable to generate test image")
            return
        }
        let sampled = try #require(ColorConversion.sRGBPixelColor(in: image, x: 2, y: 2))
        // Display P3 (0.2, 0.8, 0.4) has sRGB channel values clearly different from raw bytes (51, 204, 102)
        #expect(sampled.rgbBytes != RGBBytes(red: 51, green: 204, blue: 102))
        #expect(sampled.rgbBytes.green > sampled.rgbBytes.red)
    }

    @Test("contrastingTextColor uses linearized luminance and composites translucent colors over white")
    func contrastSelection() {
        #expect(SRGBColor.white.relativeLuminance > 0.179)
        #expect(SRGBColor.black.relativeLuminance < 0.179)
        let transparentBlack = SRGBColor(red: 0, green: 0, blue: 0, alpha: 0)
        #expect(transparentBlack.relativeLuminance > 0.9)
        #expect(ColorConversion.parseHex("#" + String(repeating: "A", count: 1000)) == nil)
    }

    @Test("ColorFormat cycles through 5 formats and handles HSL/HSV boundaries and white compositing")
    func colorFormatConversionsAndEdges() {
        #expect(ColorFormat.hexUpper.next == .hexLower)
        #expect(ColorFormat.hexLower.next == .rgb)
        #expect(ColorFormat.rgb.next == .hsl)
        #expect(ColorFormat.hsl.next == .hsv)
        #expect(ColorFormat.hsv.next == .hexUpper)

        #expect(SRGBColor.black.hslComponents == HSLComponents(hue: 0, saturation: 0, lightness: 0))
        #expect(SRGBColor.black.hsvComponents == HSVComponents(hue: 0, saturation: 0, value: 0))
        #expect(SRGBColor.white.hslComponents == HSLComponents(hue: 0, saturation: 0, lightness: 100))
        #expect(SRGBColor.white.hsvComponents == HSVComponents(hue: 0, saturation: 0, value: 100))

        let gray = SRGBColor(red: 0.5, green: 0.5, blue: 0.5)
        #expect(gray.hslComponents == HSLComponents(hue: 0, saturation: 0, lightness: 50))
        #expect(gray.hsvComponents == HSVComponents(hue: 0, saturation: 0, value: 50))

        let pureRed = SRGBColor(red: 1, green: 0, blue: 0)
        #expect(pureRed.formatted(as: .hexUpper) == "#FF0000")
        #expect(pureRed.formatted(as: .hexLower) == "#ff0000")
        #expect(pureRed.formatted(as: .rgb) == "RGB(255, 0, 0)")
        #expect(pureRed.formatted(as: .hsl) == "HSL(0°, 100%, 50%)")
        #expect(pureRed.formatted(as: .hsv) == "HSV(0°, 100%, 100%)")

        let pureGreen = SRGBColor(red: 0, green: 1, blue: 0)
        #expect(pureGreen.hslComponents.hue == 120)
        #expect(pureGreen.hsvComponents.hue == 120)

        let pureBlue = SRGBColor(red: 0, green: 0, blue: 1)
        #expect(pureBlue.hslComponents.hue == 240)
        #expect(pureBlue.hsvComponents.hue == 240)

        let semiTransparentBlack = SRGBColor(red: 0, green: 0, blue: 0, alpha: 0)
        #expect(semiTransparentBlack.formatted(as: .hexUpper, compositeAlphaOverWhite: true) == "#FFFFFF")
        #expect(semiTransparentBlack.formatted(as: .hexUpper, compositeAlphaOverWhite: false) == "#000000")
    }
}
