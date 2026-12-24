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
        let avgScale = (sx + sy) / 2
        let scale = CGSize(width: sx, height: sy)
        let mapPoint = { (point: CGPoint) in CGPoint(x: point.x * sx, y: point.y * sy) }

        switch item.kind {
        case let .mosaic(rect):
            drawEffect(.pixellate, rect: rect, in: context, info: effectContext, forPreview: forPreview)
        case let .blur(rect):
            drawEffect(.gaussianBlur, rect: rect, in: context, info: effectContext, forPreview: forPreview)
        case let .rectangle(rect):
            drawShape(rect, isEllipse: false, item: item, in: context, scale: scale)
        case let .ellipse(rect):
            drawShape(rect, isEllipse: true, item: item, in: context, scale: scale)
        case let .arrow(start, end):
            AnnotationVectorDrawer.drawArrow(
                from: mapPoint(start),
                to: mapPoint(end),
                color: item.color.cgColor,
                lineWidth: item.lineWidth * avgScale,
                in: context
            )
        case let .freehand(points):
            let mapped = points.map(mapPoint)
            AnnotationVectorDrawer.drawFreehand(
                points: mapped,
                color: item.color.cgColor,
                lineWidth: item.lineWidth * avgScale,
                in: context
            )
        case let .text(origin, content, fontSize):
            AnnotationVectorDrawer.drawText(
                content,
                at: mapPoint(origin),
                fontSize: fontSize * avgScale,
                color: item.color.nsColor,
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
        }
    }

    private static func drawShape(
        _ rect: CGRect,
        isEllipse: Bool,
        item: AnnotationItem,
        in context: CGContext,
        scale: CGSize
    ) {
        let avgScale = (scale.width + scale.height) / 2
        context.saveGState()
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth * avgScale)
        let scaled = scaleRect(rect, scaleX: scale.width, scaleY: scale.height)
        if isEllipse {
            context.strokeEllipse(in: scaled)
        } else {
            context.setLineJoin(.round)
            context.stroke(scaled)
        }
        context.restoreGState()
    }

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

private enum AnnotationVectorDrawer {
    static func drawArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return }

        let angle = atan2(dy, dx)
        let headLength = max(12, lineWidth * 4.2)
        let headWidth = headLength * 0.65
        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * headLength * 0.65,
            y: end.y - sin(angle) * headLength * 0.65
        )

        context.saveGState()
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.move(to: start)
        context.addLine(to: length > headLength ? shaftEnd : end)
        context.strokePath()

        let left = CGPoint(
            x: end.x - headLength * cos(angle) + headWidth * 0.5 * sin(angle),
            y: end.y - headLength * sin(angle) - headWidth * 0.5 * cos(angle)
        )
        let right = CGPoint(
            x: end.x - headLength * cos(angle) - headWidth * 0.5 * sin(angle),
            y: end.y - headLength * sin(angle) + headWidth * 0.5 * cos(angle)
        )
        context.move(to: end)
        context.addLine(to: left)
        context.addLine(to: right)
        context.closePath()
        context.fillPath()
        context.restoreGState()
    }

    static func drawFreehand(
        points: [CGPoint],
        color: CGColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        guard let first = points.first else { return }
        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: first)
        if points.count == 1 {
            context.addLine(to: first)
        } else {
            for point in points.dropFirst() {
                context.addLine(to: point)
            }
        }
        context.strokePath()
        context.restoreGState()
    }

    static func drawText(
        _ text: String,
        at origin: CGPoint,
        fontSize: CGFloat,
        color: NSColor,
        in context: CGContext
    ) {
        guard !text.isEmpty else { return }
        context.saveGState()
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color
        ]
        (text as NSString).draw(at: origin, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    static func drawStepCounter(
        number: Int,
        center: CGPoint,
        radius: CGFloat,
        fillColor: SRGBColor,
        in context: CGContext
    ) {
        guard radius >= 1 else { return }
        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        context.setFillColor(fillColor.cgColor)
        context.fillEllipse(in: circleRect)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
        context.setLineWidth(max(1.5, radius * 0.12))
        context.strokeEllipse(in: circleRect.insetBy(dx: 0.5, dy: 0.5))

        let luminance = 0.299 * fillColor.red + 0.587 * fillColor.green + 0.114 * fillColor.blue
        let textColor = luminance > 0.65 ? NSColor.black : NSColor.white
        let fontSize = radius * 1.05
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: textColor
        ]
        let str = "\(number)" as NSString
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        let textSize = str.size(withAttributes: attributes)
        let textOrigin = CGPoint(
            x: center.x - textSize.width / 2,
            y: center.y - textSize.height / 2
        )
        str.draw(at: textOrigin, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}
