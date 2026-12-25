import AppKit
import CoreGraphics
import CoreImage

struct AnnotationEffectContext {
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
    static let ciContext = CIContext()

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
        let effectCtx = AnnotationEffectContext(
            baseImage: baseImage,
            screenSize: screenSize,
            scaleX: scaleX,
            scaleY: scaleY,
            patchCache: nil
        )
        var priorRedactions: [(AnnotationEffectMode, CGRect)] = []
        for item in annotations {
            renderItem(
                item,
                in: context,
                effectContext: effectCtx,
                priorRedactions: priorRedactions,
                forPreview: false
            )
            appendRedactionIfNeeded(item, to: &priorRedactions)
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
        let effectCtx = AnnotationEffectContext(
            baseImage: baseImage,
            screenSize: screenSize,
            scaleX: scaleX,
            scaleY: scaleY,
            patchCache: patchCache
        )
        var priorRedactions: [(AnnotationEffectMode, CGRect)] = []
        for item in annotations {
            renderItem(
                item,
                in: context,
                effectContext: effectCtx,
                priorRedactions: priorRedactions,
                forPreview: true
            )
            appendRedactionIfNeeded(item, to: &priorRedactions)
        }
    }

    private static func appendRedactionIfNeeded(
        _ item: AnnotationItem,
        to redactions: inout [(AnnotationEffectMode, CGRect)]
    ) {
        switch item.kind {
        case let .mosaic(rect):
            redactions.append((.pixellate, rect.standardized))
        case let .blur(rect):
            redactions.append((.gaussianBlur, rect.standardized))
        default:
            break
        }
    }

    private static func renderItem(
        _ item: AnnotationItem,
        in context: CGContext,
        effectContext: AnnotationEffectContext,
        priorRedactions: [(AnnotationEffectMode, CGRect)],
        forPreview: Bool
    ) {
        let sx = forPreview ? 1 : effectContext.scaleX
        let sy = forPreview ? 1 : effectContext.scaleY
        let scale = CGSize(width: sx, height: sy)

        context.saveGState()
        defer { context.restoreGState() }
        if AnnotationEditing.tool(for: item).usesOpacity, item.opacity < 0.999 {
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
            drawMagnifier(
                spec,
                in: context,
                effectContext: effectContext,
                priorRedactions: priorRedactions,
                forPreview: forPreview
            )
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
                scale: avgScale,
                in: context
            )
        case let .freehand(points):
            AnnotationVectorDrawer.drawFreehand(
                points: points.map(mapPoint),
                color: item.color.cgColor,
                lineWidth: item.lineWidth * avgScale,
                lineStyle: item.lineStyle,
                scale: avgScale,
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
                scale: avgScale,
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
        AnnotationVectorDrawer.applyLineDash(item.lineStyle, lineWidth: scaledWidth, scale: avgScale, in: context)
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
