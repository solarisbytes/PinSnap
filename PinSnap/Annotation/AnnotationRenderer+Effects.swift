import CoreGraphics
import CoreImage

extension AnnotationRenderer {
    static func drawMagnifier(
        _ spec: MagnifierDrawSpec,
        in context: CGContext,
        effectContext: AnnotationEffectContext,
        priorRedactions: [(AnnotationEffectMode, CGRect)],
        forPreview: Bool
    ) {
        let stdSource = spec.sourceRect.standardized
        let stdTarget = spec.targetRect.standardized
        guard stdSource.width >= 1, stdSource.height >= 1, stdTarget.width >= 4, stdTarget.height >= 4 else { return }

        let sx = forPreview ? 1 : effectContext.scaleX
        let sy = forPreview ? 1 : effectContext.scaleY
        let avgScale = (sx + sy) / 2
        let scaledSource = scaleRect(stdSource, scaleX: sx, scaleY: sy)
        let scaledTarget = scaleRect(stdTarget, scaleX: sx, scaleY: sy)
        let corner = min(10 * avgScale, min(scaledTarget.width, scaledTarget.height) * 0.2)
        let targetPath: CGPath = spec.shape == .circle
            ? CGPath(ellipseIn: scaledTarget, transform: nil)
            : CGPath(roundedRect: scaledTarget, cornerWidth: corner, cornerHeight: corner, transform: nil)

        if spec.showConnector {
            drawMagnifierConnector(
                from: scaledSource,
                to: scaledTarget,
                color: spec.borderColor,
                scale: avgScale,
                in: context
            )
        }
        if let cropped = croppedMagnifierImage(
            stdSource: stdSource,
            effectContext: effectContext,
            priorRedactions: priorRedactions
        ) {
            context.saveGState()
            context.addPath(targetPath)
            context.clip()
            context.interpolationQuality = .none
            context.draw(cropped, in: scaledTarget)
            context.restoreGState()
        }
        if spec.showBorder {
            drawMagnifierBorder(
                targetPath: targetPath, sourceRect: scaledSource, color: spec.borderColor, scale: avgScale, in: context
            )
        }
    }

    private static func drawMagnifierConnector(
        from sourceRect: CGRect,
        to targetRect: CGRect,
        color: CGColor,
        scale: CGFloat,
        in context: CGContext
    ) {
        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(max(1.5, 1.8 * scale))
        context.setLineDash(phase: 0, lengths: [5 * scale, 4 * scale])
        context.move(to: CGPoint(x: sourceRect.midX, y: sourceRect.midY))
        context.addLine(to: CGPoint(x: targetRect.midX, y: targetRect.midY))
        context.strokePath()
        context.restoreGState()
    }

    private static func drawMagnifierBorder(
        targetPath: CGPath,
        sourceRect: CGRect,
        color: CGColor,
        scale: CGFloat,
        in context: CGContext
    ) {
        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(max(1.5, 2.2 * scale))
        context.addPath(targetPath)
        context.strokePath()
        context.setLineWidth(max(1, 1.2 * scale))
        context.setLineDash(phase: 0, lengths: [3 * scale, 3 * scale])
        context.stroke(sourceRect)
        context.restoreGState()
    }

    static func croppedMagnifierImage(
        stdSource: CGRect,
        effectContext: AnnotationEffectContext,
        priorRedactions: [(AnnotationEffectMode, CGRect)]
    ) -> CGImage? {
        let pixelCrop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: stdSource,
            screenSize: effectContext.screenSize,
            imagePixelSize: CGSize(width: effectContext.baseImage.width, height: effectContext.baseImage.height)
        )
        guard pixelCrop.width >= 1, pixelCrop.height >= 1 else { return nil }
        let overlappingRedactions = priorRedactions.filter { $0.1.intersects(stdSource) }
        if overlappingRedactions.isEmpty {
            return effectContext.baseImage.cropping(to: pixelCrop)
        }
        return makeRedactedMagnifierPatch(
            pixelCrop: pixelCrop,
            effectContext: effectContext,
            redactions: overlappingRedactions
        )
    }

    /// When the magnifier sample area overlaps an earlier redaction, bake the redaction into a separate local canvas
    /// first so the magnifier cannot reveal sensitive pixels.
    private static func makeRedactedMagnifierPatch(
        pixelCrop: CGRect,
        effectContext: AnnotationEffectContext,
        redactions: [(AnnotationEffectMode, CGRect)]
    ) -> CGImage? {
        let width = Int(pixelCrop.width)
        let height = Int(pixelCrop.height)
        guard width >= 1, height >= 1,
              let basePatch = effectContext.baseImage.cropping(to: pixelCrop)
        else { return nil }
        let colorSpace = makeRGBColorSpace(for: effectContext.baseImage)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let patchContext = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        patchContext.draw(basePatch, in: CGRect(x: 0, y: 0, width: width, height: height))
        let contextOriginY = CGFloat(effectContext.baseImage.height) - pixelCrop.maxY
        patchContext.translateBy(x: -pixelCrop.minX, y: -contextOriginY)
        for (mode, rect) in redactions {
            drawEffect(mode, rect: rect, in: patchContext, info: effectContext, forPreview: false)
        }
        return patchContext.makeImage()
    }

    static func drawEffect(
        _ mode: AnnotationEffectMode,
        rect localPointRect: CGRect,
        in context: CGContext,
        info: AnnotationEffectContext,
        forPreview: Bool
    ) {
        let standardized = localPointRect.standardized
        guard standardized.width >= 1, standardized.height >= 1 else { return }
        let pixelRectTopDown = CoordinateConverter.pixelCropRect(
            forLocalAppKit: standardized,
            screenSize: info.screenSize,
            imagePixelSize: CGSize(width: info.baseImage.width, height: info.baseImage.height)
        )
        guard pixelRectTopDown.width >= 1, pixelRectTopDown.height >= 1 else { return }
        let target = forPreview
            ? standardized
            : CGRect(
                x: pixelRectTopDown.minX,
                y: CGFloat(info.baseImage.height) - pixelRectTopDown.maxY,
                width: pixelRectTopDown.width,
                height: pixelRectTopDown.height
            )
        let scale = (info.scaleX + info.scaleY) / 2
        let cacheKey = EffectPatchCache.Key(
            mode: mode,
            originX: Int(pixelRectTopDown.minX.rounded()),
            originY: Int(pixelRectTopDown.minY.rounded()),
            width: Int(pixelRectTopDown.width.rounded()),
            height: Int(pixelRectTopDown.height.rounded()),
            scaleKey: Int((scale * 100).rounded())
        )
        context.saveGState()
        defer { context.restoreGState() }
        // Defense in depth: redaction effects (including the fail-closed solid-color fallback) always cover the source
        // at 100% opacity.
        context.setAlpha(1.0)
        context.clip(to: target)
        let filtered = info.patchCache?.image(for: cacheKey) ?? {
            let generated = makeFilteredPatch(
                mode: mode,
                baseImage: info.baseImage,
                pixelRectTopDown: pixelRectTopDown,
                scale: scale
            )
            if let generated {
                info.patchCache?.store(generated, for: cacheKey)
            }
            return generated
        }()
        if let filtered {
            context.draw(filtered, in: target)
        } else {
            // Fail-closed: if the redaction filter fails, cover with an opaque solid color so sensitive source pixels are never leaked.
            context.setFillColor(CGColor(gray: 0.16, alpha: 1.0))
            context.fill(target)
        }
    }

    /// Preview and export share the same CoreImage parameters and crop strictly back to the input extent to avoid edge
    /// expansion or source leakage.
    private static func makeFilteredPatch(
        mode: AnnotationEffectMode,
        baseImage: CGImage,
        pixelRectTopDown: CGRect,
        scale: CGFloat
    ) -> CGImage? {
        guard let patch = baseImage.cropping(to: pixelRectTopDown) else { return nil }
        let ciImage = CIImage(cgImage: patch)
        let extent = ciImage.extent

        let output: CIImage?
        switch mode {
        case .pixellate:
            let filter = CIFilter(name: "CIPixellate")
            filter?.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(max(8, 12 * scale), forKey: kCIInputScaleKey)
            output = filter?.outputImage?.cropped(to: extent)
        case .gaussianBlur:
            let filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(max(6, 10 * scale), forKey: kCIInputRadiusKey)
            output = filter?.outputImage?.cropped(to: extent)
        }
        guard let output else { return nil }
        let colorSpace = makeRGBColorSpace(for: baseImage)
        return ciContext.createCGImage(output, from: extent, format: .RGBA8, colorSpace: colorSpace)
    }

    private static func makeRGBColorSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }
}
