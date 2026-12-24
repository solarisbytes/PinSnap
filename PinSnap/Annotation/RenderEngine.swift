import CoreGraphics

/// 统一导出链路：原始 CGImage + 像素裁剪矩形 → 输出 CGImage。
/// 后续阶段标注与马赛克也将在同一渲染入口合成。
enum RenderEngine {
    static func renderCrop(image: CGImage, pixelRect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let target = pixelRect.standardized.intersection(bounds)
        guard !target.isNull, target.width >= 1, target.height >= 1 else { return nil }
        return image.cropping(to: target)
    }
}
