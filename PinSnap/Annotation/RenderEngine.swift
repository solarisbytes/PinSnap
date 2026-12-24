import CoreGraphics

/// 统一导出链路：原始 CGImage + 选区 + 标注 → 输出 CGImage。
/// 复制、贴图和保存共用同一个 RenderEngine，保证标注、马赛克和裁剪范围一致。
enum RenderEngine {
    static func renderCrop(image: CGImage, pixelRect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let target = pixelRect.standardized.intersection(bounds).integral
        guard !target.isNull, target.width >= 1, target.height >= 1 else { return nil }
        let width = Int(target.width)
        let height = Int(target.height)
        guard let subImage = image.cropping(to: target),
              let context = makeRGBContext(width: width, height: height, for: image)
        else {
            return nil
        }
        // 将裁剪像素拷贝进独立缓冲区，避免通过 CGDataProvider 继续持有整屏原图。
        context.draw(subImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func render(
        image: CGImage,
        pixelRect: CGRect,
        screenSize: CGSize,
        annotations: [AnnotationItem]
    ) -> CGImage? {
        guard !annotations.isEmpty else {
            return renderCrop(image: image, pixelRect: pixelRect)
        }
        guard let context = makeRGBContext(width: image.width, height: image.height, for: image) else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        AnnotationRenderer.drawAnnotations(
            annotations,
            in: context,
            baseImage: image,
            screenSize: screenSize
        )

        guard let composited = context.makeImage() else {
            return nil
        }
        return renderCrop(image: composited, pixelRect: pixelRect)
    }

    /// 按 90° 倍数无损旋转原始图像，用于贴图复制、保存与 OCR。
    static func renderRotated(image: CGImage, quarterTurns: Int) -> CGImage? {
        let turns = PinGeometry.normalizedQuarterTurns(quarterTurns)
        guard turns != 0 else { return image }

        let swapSize = (turns == 1 || turns == 3)
        let outWidth = swapSize ? image.height : image.width
        let outHeight = swapSize ? image.width : image.height
        guard let context = makeRGBContext(width: outWidth, height: outHeight, for: image) else {
            return nil
        }

        switch turns {
        case 1:
            // 顺时针 90°
            context.translateBy(x: 0, y: CGFloat(outHeight))
            context.rotate(by: -.pi / 2)
        case 2:
            context.translateBy(x: CGFloat(outWidth), y: CGFloat(outHeight))
            context.rotate(by: .pi)
        case 3:
            // 顺时针 270°（逆时针 90°）
            context.translateBy(x: CGFloat(outWidth), y: 0)
            context.rotate(by: .pi / 2)
        default:
            break
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// 保留兼容的 RGB 色彩空间（如 Display P3 / sRGB）；非 RGB 色彩空间回退到 sRGB，避免 CGContext 创建失败。
    private static func makeRGBContext(width: Int, height: Int, for image: CGImage) -> CGContext? {
        let colorSpace: CGColorSpace = if let space = image.colorSpace, space.model == .rgb {
            space
        } else {
            CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )
    }
}
