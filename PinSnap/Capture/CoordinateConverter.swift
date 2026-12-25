import CoreGraphics
import Foundation

/// Centralizes conversions among AppKit global points, Quartz global coordinates, screen-local points, and screenshot
/// pixel coordinates.
/// All methods are pure functions and do not depend on window instances.
enum CoordinateConverter {
    /// Quartz (main-screen top-left origin, y down) -> AppKit global (main-screen bottom-left origin, y up).
    static func appKitRect(fromQuartz rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        let maxY = primaryMaxY - rect.origin.y
        return CGRect(
            x: rect.origin.x,
            y: maxY - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    /// AppKit global -> Quartz global.
    static func quartzRect(fromAppKit rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        let quartzOriginY = primaryMaxY - rect.maxY
        return CGRect(x: rect.origin.x, y: quartzOriginY, width: rect.width, height: rect.height)
    }

    /// AppKit global point -> screen-local AppKit point (relative to that screen's bottom-left corner).
    static func localAppKitRect(fromGlobal rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x - screenFrame.minX,
            y: rect.origin.y - screenFrame.minY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Screen-local AppKit point -> AppKit global point.
    static func globalAppKitRect(fromLocal rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x + screenFrame.minX,
            y: rect.origin.y + screenFrame.minY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Screen-local AppKit point selection -> screenshot pixel crop rectangle.
    /// Floors the min edge and ceils the max edge to fully cover the selection, then clamps within image bounds.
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

    /// Screen-local AppKit point (bottom-left origin) -> display logical point coordinates (top-left origin, y down)
    /// for SCStreamConfiguration.sourceRect.
    static func displayLocalTopLeftRect(fromLocalAppKit rect: CGRect, screenSize: CGSize) -> CGRect {
        let standardized = rect.standardized
        return CGRect(
            x: standardized.minX,
            y: screenSize.height - standardized.maxY,
            width: standardized.width,
            height: standardized.height
        )
    }

    /// Converts a screenshot pixel step (such as 1 px / 10 px) to a point step on the current screen.
    static func pointDelta(forPixelDelta pixels: CGFloat, imagePixels: CGFloat, screenPoints: CGFloat) -> CGFloat {
        guard imagePixels > 0 else { return pixels }
        return pixels * screenPoints / imagePixels
    }
}
