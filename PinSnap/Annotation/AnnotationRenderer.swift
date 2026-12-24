import AppKit
import CoreGraphics
import CoreImage

private struct EffectContext {
    let baseImage: CGImage
    let screenSize: CGSize
    let scaleX: CGFloat
    let scaleY: CGFloat
    let patchCache: EffectPatchCache?
}

/// 预览会话级马赛克/模糊结果缓存，随 SelectionView 释放，避免每次重绘重复运行 CoreImage。
final class EffectPatchCache {
    struct Key: Hashable {
        let mode: AnnotationEffectMode
        let originX: Int
        let originY: Int
        let width: Int
        let height: Int
        let scaleKey: Int
    }

    private var entries: [Key: CGImage] = [:]
    private var insertionOrder: [Key] = []
    private let maxEntries = 64

    func image(for key: Key) -> CGImage? {
        entries[key]
    }

    func store(_ image: CGImage, for key: Key) {
        if entries[key] == nil {
            insertionOrder.append(key)
        }
        entries[key] = image
        while insertionOrder.count > maxEntries {
            let evicted = insertionOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}

enum AnnotationEffectMode: Hashable {
    case pixellate
    case gaussianBlur
}

/// 预览与导出共用的标注渲染器。
/// 坐标以原始截图局部 AppKit point（左下原点）输入，按 scaleX/scaleY 映射到目标 CGContext。
enum AnnotationRenderer {
    private static let ciContext = CIContext()

    /// 在目标 `CGContext` 中按像素分辨率绘制全部标注。
    static func drawAnnotations(
        _ annotations: [AnnotationItem],
        in context: CGContext,
        baseImage: CGImage,
        screenSize: CGSize
    ) {
        guard !annotations.isEmpty, screenSize.width > 0, screenSize.height > 0 else { return }
        let scaleX = CGFloat(baseImage.width) / screenSize.width
        let scaleY = CGFloat(baseImage.height) / screenSize.height
        let effectCtx = EffectContext(
            baseImage: baseImage,
            screenSize: screenSize,
            scaleX: scaleX,
            scaleY: scaleY,
            patchCache: nil
        )
        for item in annotations {
            renderItem(item, in: context, effectContext: effectCtx, forPreview: false)
        }
    }

    /// 在 NSView 的 `draw(_:)` 中直接预览标注（矢量用 point 坐标，效果区域共用 CoreImage 参数）。
    @MainActor
    static func drawAnnotationsForPreview(
        _ annotations: [AnnotationItem],
        in context: CGContext,
        baseImage: CGImage,
        screenSize: CGSize,
        patchCache: EffectPatchCache? = nil
    ) {
        guard !annotations.isEmpty, screenSize.width > 0, screenSize.height > 0 else { return }
        let scaleX = CGFloat(baseImage.width) / screenSize.width
        let scaleY = CGFloat(baseImage.height) / screenSize.height
        let effectCtx = EffectContext(
            baseImage: baseImage,
            screenSize: screenSize,
            scaleX: scaleX,
            scaleY: scaleY,
            patchCache: patchCache
        )
        for item in annotations {
            renderItem(item, in: context, effectContext: effectCtx, forPreview: true)
        }
    }

    private static func renderItem(
        _ item: AnnotationItem,
        in context: CGContext,
        effectContext: EffectContext,
        forPreview: Bool
    ) {
        let sx = forPreview ? 1 : effectContext.scaleX
        let sy = forPreview ? 1 : effectContext.scaleY
        let scale = CGSize(width: sx, height: sy)

        context.saveGState()
        defer { context.restoreGState() }
        if item.opacity < 0.999 {
            context.setAlpha(min(max(item.opacity, 0.1), 1.0))
        }

        switch item.kind {
        case let .mosaic(rect):
            drawEffect(.pixellate, rect: rect, in: context, info: effectContext, forPreview: forPreview)
        case let .blur(rect):
            drawEffect(.gaussianBlur, rect: rect, in: context, info: effectContext, forPreview: forPreview)
        case let .rectangle(rect):
            drawShape(rect, cornerRadius: nil, isEllipse: false, item: item, in: context, scale: scale)
        case let .roundedRectangle(rect, cornerRadius):
            drawShape(rect, cornerRadius: cornerRadius, isEllipse: false, item: item, in: context, scale: scale)
        case let .ellipse(rect):
            drawShape(rect, cornerRadius: nil, isEllipse: true, item: item, in: context, scale: scale)
        case let .magnifier(sourceRect, targetRect, _, shape, showBorder, showConnector):
            let spec = MagnifierDrawSpec(
                sourceRect: sourceRect,
                targetRect: targetRect,
                shape: shape,
                showBorder: showBorder,
                showConnector: showConnector,
                borderColor: item.color.cgColor
            )
            drawMagnifier(spec, in: context, effectContext: effectContext, forPreview: forPreview)
        default:
            drawVectorItem(item, in: context, scale: scale)
        }
    }

    private static func drawVectorItem(_ item: AnnotationItem, in context: CGContext, scale: CGSize) {
        let avgScale = (scale.width + scale.height) / 2
        let mapPoint = { (point: CGPoint) in CGPoint(x: point.x * scale.width, y: point.y * scale.height) }
        switch item.kind {
        case let .arrow(start, end):
            AnnotationVectorDrawer.drawArrow(
                from: mapPoint(start),
                to: mapPoint(end),
                color: item.color.cgColor,
                lineWidth: item.lineWidth * avgScale,
                lineStyle: item.lineStyle,
                doubleHeaded: item.arrowStyle == .double,
                in: context
            )
        case let .freehand(points):
            AnnotationVectorDrawer.drawFreehand(
                points: points.map(mapPoint),
                color: item.color.cgColor,
                lineWidth: item.lineWidth * avgScale,
                lineStyle: item.lineStyle,
                in: context
            )
        case let .text(origin, content, fontSize):
            AnnotationVectorDrawer.drawText(
                content,
                at: mapPoint(origin),
                fontSize: fontSize * avgScale,
                color: item.color.nsColor,
                textStyle: item.textStyle,
                scale: avgScale,
                in: context
            )
        case let .stepCounter(center, number, radius):
            AnnotationVectorDrawer.drawStepCounter(
                number: number,
                center: mapPoint(center),
                radius: radius * avgScale,
                fillColor: item.color,
                in: context
            )
        default:
            break
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func drawShape(
        _ rect: CGRect,
        cornerRadius: CGFloat?,
        isEllipse: Bool,
        item: AnnotationItem,
        in context: CGContext,
        scale: CGSize
    ) {
        let avgScale = (scale.width + scale.height) / 2
        let scaledWidth = item.lineWidth * avgScale
        context.saveGState()
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(scaledWidth)
        AnnotationVectorDrawer.applyLineDash(item.lineStyle, lineWidth: scaledWidth, in: context)
        let scaled = scaleRect(rect, scaleX: scale.width, scaleY: scale.height)
        if isEllipse {
            context.strokeEllipse(in: scaled)
        } else if let cornerRadius, cornerRadius > 0 {
            let maxRadius = min(scaled.width, scaled.height) / 2
            let radius = min(cornerRadius * avgScale, maxRadius)
            let path = CGPath(roundedRect: scaled, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.addPath(path)
            context.strokePath()
        } else {
            context.setLineJoin(.round)
            context.stroke(scaled)
        }
        context.restoreGState()
    }

    private struct MagnifierDrawSpec {
        let sourceRect: CGRect
        let targetRect: CGRect
        let shape: MagnifierShape
        let showBorder: Bool
        let showConnector: Bool
        let borderColor: CGColor
    }

    private static func drawMagnifier(
        _ spec: MagnifierDrawSpec,
        in context: CGContext,
        effectContext: EffectContext,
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
            context.saveGState()
            context.setStrokeColor(spec.borderColor)
            context.setLineWidth(max(1.5, 1.8 * avgScale))
            context.setLineDash(phase: 0, lengths: [5 * avgScale, 4 * avgScale])
            context.move(to: CGPoint(x: scaledSource.midX, y: scaledSource.midY))
            context.addLine(to: CGPoint(x: scaledTarget.midX, y: scaledTarget.midY))
            context.strokePath()
            context.restoreGState()
        }

        let pixelCrop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: stdSource,
            screenSize: effectContext.screenSize,
            imagePixelSize: CGSize(width: effectContext.baseImage.width, height: effectContext.baseImage.height)
        )
        let cropped = (pixelCrop.width >= 1 && pixelCrop.height >= 1)
            ? effectContext.baseImage.cropping(to: pixelCrop)
            : nil
        if let cropped {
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

    private static func scaleRect(_ rect: CGRect, scaleX: CGFloat, scaleY: CGFloat) -> CGRect {
        let standardized = rect.standardized
        return CGRect(
            x: standardized.minX * scaleX,
            y: standardized.minY * scaleY,
            width: standardized.width * scaleX,
            height: standardized.height * scaleY
        )
    }
}

extension AnnotationRenderer {
    private static func drawEffect(
        _ mode: AnnotationEffectMode,
        rect localPointRect: CGRect,
        in context: CGContext,
        info: EffectContext,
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
        let colorSpace = baseImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
        return ciContext.createCGImage(output, from: extent, format: .RGBA8, colorSpace: colorSpace)
    }
}
