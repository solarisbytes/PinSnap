import AppKit
import CoreGraphics
import Foundation

struct RGBBytes: Equatable, Sendable {
    let red: Int
    let green: Int
    let blue: Int
}

struct HSLComponents: Equatable, Sendable {
    let hue: Int
    let saturation: Int
    let lightness: Int
}

struct HSVComponents: Equatable, Sendable {
    let hue: Int
    let saturation: Int
    let value: Int
}

enum ColorFormat: String, CaseIterable, Equatable, Sendable {
    case hexUpper
    case hexLower
    case rgb
    case hsl
    case hsv

    var next: ColorFormat {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + 1) % all.count]
    }

    var shortLabel: String {
        switch self {
        case .hexUpper: "HEX"
        case .hexLower: "hex"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .hsv: "HSV"
        }
    }
}

/// sRGB color value (components in 0...1), used as the unified color representation for color picking, swatches, and
/// annotations.
struct SRGBColor: Equatable, Sendable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    static let red = SRGBColor(red: 1.0, green: 0.23, blue: 0.19)
    static let orange = SRGBColor(red: 1.0, green: 0.58, blue: 0.0)
    static let yellow = SRGBColor(red: 1.0, green: 0.80, blue: 0.0)
    static let green = SRGBColor(red: 0.20, green: 0.78, blue: 0.35)
    static let blue = SRGBColor(red: 0.0, green: 0.48, blue: 1.0)
    static let white = SRGBColor(red: 1.0, green: 1.0, blue: 1.0)
    static let black = SRGBColor(red: 0.0, green: 0.0, blue: 0.0)

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var cgColor: CGColor {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let color = CGColor(colorSpace: space, components: [red, green, blue, alpha])
        else {
            return CGColor(red: red, green: green, blue: blue, alpha: alpha)
        }
        return color
    }

    /// 0...255 integer RGB components.
    var rgbBytes: RGBBytes {
        RGBBytes(
            red: Int((red * 255).rounded()),
            green: Int((green * 255).rounded()),
            blue: Int((blue * 255).rounded())
        )
    }

    /// Formats as uppercase `#RRGGBB`.
    var hexString: String {
        let bytes = rgbBytes
        return String(format: "#%02X%02X%02X", bytes.red, bytes.green, bytes.blue)
    }

    /// Formats as lowercase `#rrggbb`.
    var lowercaseHexString: String {
        let bytes = rgbBytes
        return String(format: "#%02x%02x%02x", bytes.red, bytes.green, bytes.blue)
    }

    /// Formats as `RGB(r, g, b)`.
    var rgbString: String {
        let bytes = rgbBytes
        return "RGB(\(bytes.red), \(bytes.green), \(bytes.blue))"
    }

    /// Opaque sRGB color composited over white.
    var compositedOverWhite: SRGBColor {
        SRGBColor(
            red: red * alpha + (1 - alpha),
            green: green * alpha + (1 - alpha),
            blue: blue * alpha + (1 - alpha),
            alpha: 1
        )
    }

    /// Standard sRGB -> HSL integer components (H: 0...359, S/L: 0...100).
    var hslComponents: HSLComponents {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let delta = maxC - minC
        let lightness = (maxC + minC) / 2
        guard delta > 1e-6 else {
            return HSLComponents(hue: 0, saturation: 0, lightness: Int((lightness * 100).rounded()))
        }
        let saturation = lightness > 0.5 ? delta / (2 - maxC - minC) : delta / (maxC + minC)
        let hue = Self.computeHueDegrees(red: red, green: green, blue: blue, maxC: maxC, delta: delta)
        return HSLComponents(
            hue: hue,
            saturation: Int((saturation * 100).rounded()),
            lightness: Int((lightness * 100).rounded())
        )
    }

    /// Standard sRGB -> HSV integer components (H: 0...359, S/V: 0...100).
    var hsvComponents: HSVComponents {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let delta = maxC - minC
        let value = maxC
        guard delta > 1e-6, maxC > 1e-6 else {
            return HSVComponents(hue: 0, saturation: 0, value: Int((value * 100).rounded()))
        }
        let saturation = delta / maxC
        let hue = Self.computeHueDegrees(red: red, green: green, blue: blue, maxC: maxC, delta: delta)
        return HSVComponents(
            hue: hue,
            saturation: Int((saturation * 100).rounded()),
            value: Int((value * 100).rounded())
        )
    }

    /// Formats as `HSL(h°, s%, l%)`.
    var hslString: String {
        let hsl = hslComponents
        return "HSL(\(hsl.hue)°, \(hsl.saturation)%, \(hsl.lightness)%)"
    }

    /// Formats as `HSV(h°, s%, v%)`.
    var hsvString: String {
        let hsv = hsvComponents
        return "HSV(\(hsv.hue)°, \(hsv.saturation)%, \(hsv.value)%)"
    }

    func formatted(as format: ColorFormat, compositeAlphaOverWhite: Bool = false) -> String {
        let target = compositeAlphaOverWhite && alpha < 0.999 ? compositedOverWhite : self
        return switch format {
        case .hexUpper: target.hexString
        case .hexLower: target.lowercaseHexString
        case .rgb: target.rgbString
        case .hsl: target.hslString
        case .hsv: target.hsvString
        }
    }

    /// Relative luminance (WCAG / ITU-R BT.709 linearized sRGB); translucent colors are composited over white, used to
    /// choose black or white text on color swatches.
    var relativeLuminance: CGFloat {
        let composited = compositedOverWhite
        return 0.2126 * Self.linearize(composited.red)
            + 0.7152 * Self.linearize(composited.green)
            + 0.0722 * Self.linearize(composited.blue)
    }

    var contrastingTextColor: NSColor {
        relativeLuminance > 0.179 ? .black : .white
    }

    private static func computeHueDegrees(
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        maxC: CGFloat,
        delta: CGFloat
    ) -> Int {
        let rawHue: CGFloat = if maxC == red {
            ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        } else if maxC == green {
            (blue - red) / delta + 2
        } else {
            (red - green) / delta + 4
        }
        var degrees = rawHue * 60
        if degrees < 0 { degrees += 360 }
        return Int(degrees.rounded()) % 360
    }

    private static func linearize(_ channel: CGFloat) -> CGFloat {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}

/// Pure utilities for color parsing and color-space conversion.
enum ColorConversion {
    /// Parses color strings in `#RGB`, `#RRGGBB`, or `#RRGGBBAA` format.
    /// Accepts only hex strings with a `#` prefix that strictly match after trimming whitespace.
    static func parseHex(_ raw: String) -> (hex: String, color: SRGBColor)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let body = trimmed.dropFirst()
        let count = body.count
        guard count == 3 || count == 6 || count == 8, body.allSatisfy(\.isHexDigit) else { return nil }
        let bodyString = String(body)

        switch count {
        case 3:
            let chars = Array(bodyString)
            guard let red = UInt8(String([chars[0], chars[0]]), radix: 16),
                  let green = UInt8(String([chars[1], chars[1]]), radix: 16),
                  let blue = UInt8(String([chars[2], chars[2]]), radix: 16)
            else { return nil }
            let color = SRGBColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255)
            return (color.hexString, color)

        case 6:
            guard let value = UInt32(bodyString, radix: 16) else { return nil }
            let red = CGFloat((value >> 16) & 0xFF) / 255
            let green = CGFloat((value >> 8) & 0xFF) / 255
            let blue = CGFloat(value & 0xFF) / 255
            let color = SRGBColor(red: red, green: green, blue: blue)
            return (color.hexString, color)

        case 8:
            guard let value = UInt32(bodyString, radix: 16) else { return nil }
            let red = CGFloat((value >> 24) & 0xFF) / 255
            let green = CGFloat((value >> 16) & 0xFF) / 255
            let blue = CGFloat((value >> 8) & 0xFF) / 255
            let alpha = CGFloat(value & 0xFF) / 255
            let color = SRGBColor(red: red, green: green, blue: blue, alpha: alpha)
            return (String(format: "#%@", bodyString.uppercased()), color)

        default:
            return nil
        }
    }

    /// Reads the color at the specified pixel (top-left origin) of a `CGImage` and converts it to the sRGB color space.
    static func sRGBPixelColor(in image: CGImage, x pixelX: Int, y pixelY: Int) -> SRGBColor? {
        guard image.width > 0, image.height > 0 else { return nil }
        let clampedX = min(max(pixelX, 0), image.width - 1)
        let clampedY = min(max(pixelY, 0), image.height - 1)

        guard let singlePixel = image.cropping(to: CGRect(x: clampedX, y: clampedY, width: 1, height: 1)),
              let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        var pixel: [UInt8] = [0, 0, 0, 0]
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: srgbSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.draw(singlePixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let alpha = CGFloat(pixel[3]) / 255
        if alpha > 0, alpha < 1 {
            return SRGBColor(
                red: CGFloat(pixel[0]) / 255 / alpha,
                green: CGFloat(pixel[1]) / 255 / alpha,
                blue: CGFloat(pixel[2]) / 255 / alpha,
                alpha: alpha
            )
        }
        return SRGBColor(
            red: CGFloat(pixel[0]) / 255,
            green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255,
            alpha: alpha
        )
    }
}
