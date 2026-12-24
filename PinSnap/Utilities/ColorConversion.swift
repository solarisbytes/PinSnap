import AppKit
import CoreGraphics
import Foundation

struct RGBBytes: Equatable, Sendable {
    let red: Int
    let green: Int
    let blue: Int
}

/// sRGB 颜色值（各分量范围 0...1），作为取色、色卡与标注模型的统一颜色表示。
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

    /// 0...255 整数 RGB 分量。
    var rgbBytes: RGBBytes {
        RGBBytes(
            red: Int((red * 255).rounded()),
            green: Int((green * 255).rounded()),
            blue: Int((blue * 255).rounded())
        )
    }

    /// 格式化为大写 `#RRGGBB`。
    var hexString: String {
        let bytes = rgbBytes
        return String(format: "#%02X%02X%02X", bytes.red, bytes.green, bytes.blue)
    }

    /// 格式化为 `RGB(r, g, b)`。
    var rgbString: String {
        let bytes = rgbBytes
        return "RGB(\(bytes.red), \(bytes.green), \(bytes.blue))"
    }

    /// 相对亮度（WCAG / ITU-R BT.709 线性化 sRGB），半透明颜色按白底合成后计算，用于决定色卡文字用黑还是白。
    var relativeLuminance: CGFloat {
        let compositedRed = red * alpha + (1 - alpha)
        let compositedGreen = green * alpha + (1 - alpha)
        let compositedBlue = blue * alpha + (1 - alpha)
        return 0.2126 * Self.linearize(compositedRed)
            + 0.7152 * Self.linearize(compositedGreen)
            + 0.0722 * Self.linearize(compositedBlue)
    }

    var contrastingTextColor: NSColor {
        relativeLuminance > 0.179 ? .black : .white
    }

    private static func linearize(_ channel: CGFloat) -> CGFloat {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}

/// 颜色解析与色彩空间转换纯工具。
enum ColorConversion {
    /// 解析 `#RGB`、`#RRGGBB` 或 `#RRGGBBAA` 格式的颜色字符串。
    /// 仅接受带 `#` 前缀且首尾去空白后严格匹配的 hex 字符串。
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

    /// 读取 `CGImage` 指定像素（左上原点）的颜色并转换到 sRGB 色彩空间。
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
