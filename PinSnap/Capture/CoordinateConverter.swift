import CoreGraphics
import Foundation

/// 集中管理 AppKit 全局 point、Quartz 全局坐标、屏幕局部 point 与截图像素坐标之间的转换。
/// 所有方法均为纯函数，不依赖窗口实例。
enum CoordinateConverter {
    /// Quartz（主屏左上原点，y 向下）→ AppKit 全局（主屏左下原点，y 向上）。
    static func appKitRect(fromQuartz rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        let maxY = primaryMaxY - rect.origin.y
        return CGRect(
            x: rect.origin.x,
            y: maxY - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    /// AppKit 全局 → Quartz 全局。
    static func quartzRect(fromAppKit rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        let quartzOriginY = primaryMaxY - rect.maxY
        return CGRect(x: rect.origin.x, y: quartzOriginY, width: rect.width, height: rect.height)
    }

    /// AppKit 全局 point → 屏幕局部 AppKit point（相对该屏幕左下角）。
    static func localAppKitRect(fromGlobal rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x - screenFrame.minX,
            y: rect.origin.y - screenFrame.minY,
            width: rect.width,
            height: rect.height
        )
    }

    /// 屏幕局部 AppKit point → AppKit 全局 point。
    static func globalAppKitRect(fromLocal rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x + screenFrame.minX,
            y: rect.origin.y + screenFrame.minY,
            width: rect.width,
            height: rect.height
        )
    }

    /// 屏幕局部 AppKit point 选区 → 截图像素裁剪矩形。
    /// 向下取整 min 边、向上取整 max 边以完整覆盖选区，并 clamp 到图像边界内。
    static func pixelCropRect(
        forLocalAppKit rect: CGRect,
        screenSize: CGSize,
        imagePixelSize: CGSize
    ) -> CGRect {
        let standardized = rect.standardized
        guard screenSize.width > 0, screenSize.height > 0,
              standardized.width > 0, standardized.height > 0
        else { return .zero }
        let scaleX = imagePixelSize.width / screenSize.width
        let scaleY = imagePixelSize.height / screenSize.height
        let topOffsetY = screenSize.height - standardized.maxY

        let epsilon: CGFloat = 1e-6
        let rawMinX = (standardized.minX * scaleX + epsilon).rounded(.down)
        let rawMaxX = (standardized.maxX * scaleX - epsilon).rounded(.up)
        let rawMinY = (topOffsetY * scaleY + epsilon).rounded(.down)
        let rawMaxY = ((topOffsetY + standardized.height) * scaleY - epsilon).rounded(.up)

        let minX = min(max(rawMinX, 0), imagePixelSize.width)
        let maxX = min(max(rawMaxX, minX), imagePixelSize.width)
        let minY = min(max(rawMinY, 0), imagePixelSize.height)
        let maxY = min(max(rawMaxY, minY), imagePixelSize.height)

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 屏幕局部 AppKit point（左下原点）→ 该显示器逻辑点坐标（左上原点，y 向下），供 SCStreamConfiguration.sourceRect 使用。
    static func displayLocalTopLeftRect(fromLocalAppKit rect: CGRect, screenSize: CGSize) -> CGRect {
        let standardized = rect.standardized
        return CGRect(
            x: standardized.minX,
            y: screenSize.height - standardized.maxY,
            width: standardized.width,
            height: standardized.height
        )
    }

    /// 将截图像素步进（如 1 px / 10 px）换算为当前屏幕上的 point 步进。
    static func pointDelta(forPixelDelta pixels: CGFloat, imagePixels: CGFloat, screenPoints: CGFloat) -> CGFloat {
        guard imagePixels > 0 else { return pixels }
        return pixels * screenPoints / imagePixels
    }
}
