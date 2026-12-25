import CoreGraphics
import CoreImage

extension AnnotationRenderer {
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

    /// 放大镜采样区与先前打码区重叠时，先在独立局部画布烘焙遮挡结果，防止放大镜穿透还原敏感像素。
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
        // 纵深防御：打码效果（含 fail-closed 纯色兜底）始终以 100% 不透明度覆盖原图。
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
            // fail-closed：打码滤镜失败时使用不透明纯色遮挡，绝不泄漏原图敏感像素。
            context.setFillColor(CGColor(gray: 0.16, alpha: 1.0))
            context.fill(target)
        }
    }

    /// 预览与导出共用同一 CoreImage 参数，且严格裁剪回输入 extent，避免边缘扩大或原图泄漏。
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
