import CoreGraphics

/// Export margin expanded on all four sides.
struct EdgePadding<T: Sendable & Equatable>: Equatable, Sendable {
    let top: T
    let bottom: T
    let left: T
    let right: T
}

/// Optional export style (rounded rectangle, outer border, outer shadow). Off by default to preserve exact 1:1 pixel
/// cropping.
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

    /// Computes the shadow/border expansion margin in point space to avoid clipping in export.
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

/// Unified export pipeline: source CGImage + selection + annotations -> output CGImage.
/// Copy, pin, and save share the same RenderEngine so annotations, redactions, and crop bounds stay consistent.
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
        // Copy cropped pixels into an independent buffer so CGDataProvider does not keep the full-screen source image
        // alive.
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
            // Composite directly into the target cropped canvas to avoid allocating a full-screen RGBA buffer for a
            // small selection.
            guard let target = resolvedCropRect(image: image, pixelRect: pixelRect) else { return nil }
            let targetWidth = Int(target.width)
            let targetHeight = Int(target.height)
            cropped = PerformanceSignpost.measure("RenderAnnotations") {
                guard let context = makeRGBContext(width: targetWidth, height: targetHeight, for: image) else {
                    return nil
                }
                // pixelRect uses the image's top-left origin, while CGContext uses bottom-left as the user-space
                // origin.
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

    /// Renders a sub-rectangle of a screen image (and its annotations) directly into a fixed output pixel canvas
    /// with a single sampling pass, without intermediate crop-rect integer rounding.
    static func renderContentRegion(
        image: CGImage,
        baseScreenSize: CGSize,
        sourceRect: CGRect,
        targetPixelSize: CGSize,
        annotations: [AnnotationItem],
        exportStyle: ExportStyle = .none,
        pointScale: CGFloat = 1
    ) -> CGImage? {
        guard sourceRect.width > 0, sourceRect.height > 0,
              baseScreenSize.width > 0, baseScreenSize.height > 0,
              let context = targetPixelContext(targetPixelSize, for: image)
        else { return nil }
        let width = context.width
        let height = context.height

        let baseScaleX = CGFloat(image.width) / baseScreenSize.width
        let baseScaleY = CGFloat(image.height) / baseScreenSize.height
        let outputScaleX = CGFloat(width) / sourceRect.width
        let outputScaleY = CGFloat(height) / sourceRect.height
        context.interpolationQuality = .high
        context.translateBy(x: -sourceRect.minX * outputScaleX, y: -sourceRect.minY * outputScaleY)
        context.scaleBy(x: outputScaleX / baseScaleX, y: outputScaleY / baseScaleY)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !annotations.isEmpty {
            AnnotationRenderer.drawAnnotations(
                annotations,
                in: context,
                baseImage: image,
                screenSize: baseScreenSize
            )
        }
        guard let rendered = context.makeImage() else { return nil }
        guard !exportStyle.isDefault else { return rendered }
        return applyExportStyle(to: rendered, style: exportStyle, scale: max(1, pointScale))
    }

    /// Draws an intermediate source patch into a fixed-size output canvas, applying the optional export style.
    static func renderResized(
        image: CGImage,
        targetPixelSize: CGSize,
        exportStyle: ExportStyle = .none,
        pointScale: CGFloat = 1
    ) -> CGImage? {
        guard let context = targetPixelContext(targetPixelSize, for: image) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        guard let resized = context.makeImage() else { return nil }
        guard !exportStyle.isDefault else { return resized }
        return applyExportStyle(to: resized, style: exportStyle, scale: max(1, pointScale))
    }

    private static func targetPixelContext(
        _ targetPixelSize: CGSize,
        for image: CGImage
    ) -> CGContext? {
        guard let width = Int(exactly: targetPixelSize.width.rounded()),
              let height = Int(exactly: targetPixelSize.height.rounded()),
              width > 0, height > 0
        else { return nil }
        return makeRGBContext(width: width, height: height, for: image)
    }

    /// Applies rounded corners, outer border, and soft outer shadow to the cropped image, preserving alpha and
    /// expanding the canvas to prevent clipping.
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

    /// Losslessly transforms the image by rotation and mirroring for pin copy, save, OCR, and barcode detection.
    static func renderTransformed(image: CGImage, orientation: PinOrientation) -> CGImage? {
        guard !orientation.isIdentity else { return image }

        let swapSize = orientation.swapsDimensions
        let outWidth = swapSize ? image.height : image.width
        let outHeight = swapSize ? image.width : image.height
        guard let context = makeRGBContext(width: outWidth, height: outHeight, for: image) else {
            return nil
        }

        let drawSize = PinGeometry.applyOrientation(
            orientation,
            in: context,
            outputSize: CGSize(width: outWidth, height: outHeight)
        )
        context.draw(image, in: CGRect(origin: .zero, size: drawSize))
        return context.makeImage()
    }

    /// Losslessly rotates the source image by multiples of 90° for pin copy, save, and OCR.
    static func renderRotated(image: CGImage, quarterTurns: Int) -> CGImage? {
        renderTransformed(image: image, orientation: PinOrientation(quarterTurns: quarterTurns))
    }

    /// Preserves compatible RGB color spaces (such as Display P3 / sRGB); non-RGB color spaces fall back to sRGB to
    /// avoid CGContext creation failure.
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
