import CoreGraphics

/// 导出的四边外扩边距。
struct EdgePadding<T: Sendable & Equatable>: Equatable, Sendable {
    let top: T
    let bottom: T
    let left: T
    let right: T
}

/// 可选导出样式（圆角矩形、外边框、外阴影）。默认关闭，保证 1:1 精准像素裁剪。
struct ExportStyle: Equatable, Sendable {
    var cornerRadius: CGFloat
    var borderWidth: CGFloat
    var borderColor: SRGBColor
    var shadowEnabled: Bool
    var shadowBlur: CGFloat
    var shadowOffsetY: CGFloat
    var shadowOpacity: CGFloat

    static let none = ExportStyle(
        cornerRadius: 0,
        borderWidth: 0,
        borderColor: .white,
        shadowEnabled: false,
        shadowBlur: 0,
        shadowOffsetY: 0,
        shadowOpacity: 0
    )

    static let cardPreset = ExportStyle(
        cornerRadius: 12,
        borderWidth: 1,
        borderColor: .white,
        shadowEnabled: true,
        shadowBlur: 18,
        shadowOffsetY: -6,
        shadowOpacity: 0.30
    )

    var isDefault: Bool {
        cornerRadius <= 0 && borderWidth <= 0 && !shadowEnabled
    }

    /// 计算阴影/边框在 point 空间的外扩边距，避免导出裁切。
    func pointPadding() -> EdgePadding<CGFloat> {
        guard !isDefault else { return EdgePadding(top: 0, bottom: 0, left: 0, right: 0) }
        let borderPad = max(0, borderWidth)
        guard shadowEnabled, shadowBlur > 0, shadowOpacity > 0 else {
            return EdgePadding(top: borderPad, bottom: borderPad, left: borderPad, right: borderPad)
        }
        let spread = ceil(shadowBlur * 1.5)
        let extraTop = max(0, spread + shadowOffsetY) + borderPad
        let extraBottom = max(0, spread - shadowOffsetY) + borderPad
        let extraSide = spread + borderPad
        return EdgePadding(top: extraTop, bottom: extraBottom, left: extraSide, right: extraSide)
    }

    func pixelPadding(scale: CGFloat) -> EdgePadding<Int> {
        let clampedScale = max(1, scale)
        let pad = pointPadding()
        return EdgePadding(
            top: Int(ceil(pad.top * clampedScale)),
            bottom: Int(ceil(pad.bottom * clampedScale)),
            left: Int(ceil(pad.left * clampedScale)),
            right: Int(ceil(pad.right * clampedScale))
        )
    }
}

/// 统一导出链路：原始 CGImage + 选区 + 标注 → 输出 CGImage。
/// 复制、贴图和保存共用同一个 RenderEngine，保证标注、马赛克和裁剪范围一致。
enum RenderEngine {
    private static func resolvedCropRect(image: CGImage, pixelRect: CGRect) -> CGRect? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let target = pixelRect.standardized.intersection(bounds).integral
        guard !target.isNull, target.width >= 1, target.height >= 1 else { return nil }
        return target
    }

    static func renderCrop(image: CGImage, pixelRect: CGRect) -> CGImage? {
        guard let target = resolvedCropRect(image: image, pixelRect: pixelRect) else { return nil }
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
        annotations: [AnnotationItem],
        exportStyle: ExportStyle = .none
    ) -> CGImage? {
        let cropped: CGImage?
        if annotations.isEmpty {
            cropped = renderCrop(image: image, pixelRect: pixelRect)
        } else {
            // 直接在目标裁剪画布中合成，避免仅为小选区分配整张全屏 RGBA 缓冲。
            guard let target = resolvedCropRect(image: image, pixelRect: pixelRect) else { return nil }
            let targetWidth = Int(target.width)
            let targetHeight = Int(target.height)
            cropped = PerformanceSignpost.measure("RenderAnnotations") {
                guard let context = makeRGBContext(width: targetWidth, height: targetHeight, for: image) else {
                    return nil
                }
                // pixelRect 以图像左上为原点，而 CGContext 以左下为用户坐标原点。
                let contextOriginY = CGFloat(image.height) - target.maxY
                context.translateBy(x: -target.minX, y: -contextOriginY)
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                AnnotationRenderer.drawAnnotations(
                    annotations,
                    in: context,
                    baseImage: image,
                    screenSize: screenSize
                )
                return context.makeImage()
            }
        }
        guard let cropped else { return nil }
        guard !exportStyle.isDefault else { return cropped }
        let scale = screenSize.width > 0 ? CGFloat(image.width) / screenSize.width : 1
        return applyExportStyle(to: cropped, style: exportStyle, scale: scale)
    }

    /// 对已裁剪图像叠加圆角矩形、外边框与柔和外阴影，保留 Alpha 透明通道并自动外扩画布防止裁切。
    static func applyExportStyle(
        to image: CGImage,
        style: ExportStyle,
        scale: CGFloat = 1
    ) -> CGImage? {
        guard !style.isDefault else { return image }
        let effectiveScale = max(1, scale)
        let pad = style.pixelPadding(scale: effectiveScale)
        let outWidth = image.width + pad.left + pad.right
        let outHeight = image.height + pad.top + pad.bottom
        guard outWidth > 0, outHeight > 0,
              let context = makeRGBContext(width: outWidth, height: outHeight, for: image)
        else {
            return nil
        }

        let contentRect = CGRect(
            x: CGFloat(pad.left),
            y: CGFloat(pad.bottom),
            width: CGFloat(image.width),
            height: CGFloat(image.height)
        )
        let maxRadius = min(contentRect.width, contentRect.height) / 2
        let radius = min(max(0, style.cornerRadius * effectiveScale), maxRadius)
        let clipPath = CGPath(roundedRect: contentRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        drawExportShadow(in: context, clipPath: clipPath, style: style, scale: effectiveScale)

        context.saveGState()
        context.addPath(clipPath)
        context.clip()
        context.draw(image, in: contentRect)
        context.restoreGState()

        drawExportBorder(
            in: context,
            contentRect: contentRect,
            radius: radius,
            style: style,
            scale: effectiveScale
        )
        return context.makeImage()
    }

    private static func drawExportShadow(
        in context: CGContext,
        clipPath: CGPath,
        style: ExportStyle,
        scale: CGFloat
    ) {
        guard style.shadowEnabled, style.shadowBlur > 0, style.shadowOpacity > 0 else { return }
        context.saveGState()
        let shadowColor = CGColor(gray: 0, alpha: min(max(style.shadowOpacity, 0), 1))
        context.setShadow(
            offset: CGSize(width: 0, height: style.shadowOffsetY * scale),
            blur: style.shadowBlur * scale,
            color: shadowColor
        )
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.addPath(clipPath)
        context.fillPath()
        context.restoreGState()
    }

    private static func drawExportBorder(
        in context: CGContext,
        contentRect: CGRect,
        radius: CGFloat,
        style: ExportStyle,
        scale: CGFloat
    ) {
        guard style.borderWidth > 0 else { return }
        context.saveGState()
        let lineWidth = style.borderWidth * scale
        let borderRect = contentRect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        guard !borderRect.isNull, borderRect.width > 0, borderRect.height > 0 else { return }
        let maxBorderRadius = min(borderRect.width, borderRect.height) / 2
        let borderRadius = min(max(0, radius - lineWidth / 2), maxBorderRadius)
        let borderPath = CGPath(
            roundedRect: borderRect,
            cornerWidth: borderRadius,
            cornerHeight: borderRadius,
            transform: nil
        )
        context.setStrokeColor(style.borderColor.cgColor)
        context.setLineWidth(lineWidth)
        context.addPath(borderPath)
        context.strokePath()
        context.restoreGState()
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
