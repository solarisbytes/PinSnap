import CoreGraphics
import Foundation

/// 贴图二次标注纯几何与烘焙工具。
enum PinAnnotationGeometry {
    static func viewToLogical(_ point: CGPoint, viewSize: CGSize, logicalSize: CGSize) -> CGPoint {
        guard viewSize.width > 0, viewSize.height > 0, logicalSize.width > 0, logicalSize.height > 0 else {
            return point
        }
        return CGPoint(
            x: point.x * (logicalSize.width / viewSize.width),
            y: point.y * (logicalSize.height / viewSize.height)
        )
    }

    static func logicalToView(_ point: CGPoint, viewSize: CGSize, logicalSize: CGSize) -> CGPoint {
        guard viewSize.width > 0, viewSize.height > 0, logicalSize.width > 0, logicalSize.height > 0 else {
            return point
        }
        return CGPoint(
            x: point.x * (viewSize.width / logicalSize.width),
            y: point.y * (viewSize.height / logicalSize.height)
        )
    }

    /// 将独立浮动工具栏放置在贴图外侧（优先下方，不足则上方，最终 clamp 在可视屏幕内），适配极小尺寸贴图。
    static func toolbarPanelFrame(
        toolbarSize: CGSize,
        aroundPinFrame pinFrame: CGRect,
        visibleFrame: CGRect,
        spacing: CGFloat = 8,
        margin: CGFloat = 6
    ) -> CGRect {
        let clampedSize = CGSize(
            width: min(toolbarSize.width, max(1, visibleFrame.width - margin * 2)),
            height: min(toolbarSize.height, max(1, visibleFrame.height - margin * 2))
        )
        var originY = pinFrame.minY - spacing - clampedSize.height
        if originY < visibleFrame.minY + margin {
            originY = pinFrame.maxY + spacing
        }
        if originY + clampedSize.height > visibleFrame.maxY - margin {
            originY = max(visibleFrame.minY + margin, visibleFrame.maxY - clampedSize.height - margin)
        }
        let preferredX = pinFrame.midX - clampedSize.width / 2
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - clampedSize.width - margin)
        let originX = min(max(preferredX, minX), maxX)
        return CGRect(origin: CGPoint(x: originX, y: originY), size: clampedSize)
    }

    /// 将矢量标注按贴图逻辑像素坐标系烘焙到已包含当前视觉方向的底图上（不额外叠加阴影）。
    static func bakeAnnotatedImage(
        baseImage: CGImage,
        logicalSize: CGSize,
        annotations: [AnnotationItem]
    ) -> CGImage? {
        guard !annotations.isEmpty else { return baseImage }
        let fullPixelRect = CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height)
        return RenderEngine.render(
            image: baseImage,
            pixelRect: fullPixelRect,
            screenSize: logicalSize,
            annotations: annotations,
            exportStyle: .none
        )
    }
}
