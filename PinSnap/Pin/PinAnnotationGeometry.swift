import CoreGraphics
import Foundation

/// Pure geometry and baking utilities for pin re-annotation.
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

    /// Places the standalone floating toolbar outside the pin (below first, above if needed, finally clamped within the
    /// visible screen), supporting very small pins.
    static func toolbarPanelFrame(
        toolbarSize: CGSize,
        aroundPinFrame pinFrame: CGRect,
        visibleFrame: CGRect,
        spacing: CGFloat = 8,
        margin: CGFloat = 6
    ) -> CGRect {
        FloatingPlacement.frameBelowOrAbove(
            size: toolbarSize,
            anchor: pinFrame,
            in: visibleFrame,
            gap: spacing,
            margin: margin,
            alignment: .center,
            preferBelow: true,
            clampsSize: true
        )
    }

    /// Bakes vector annotations into the base image already oriented to the current visual direction, using pin logical
    /// pixel coordinates (no extra shadow overlay).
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
