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

/// Session-scoped mosaic/blur result cache for preview; released with SelectionView to avoid rerunning CoreImage on
/// every redraw.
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

/// Annotation renderer shared by preview and export.
/// Coordinates are input in the original screenshot's local AppKit points (bottom-left origin) and mapped to the target
/// CGContext by scaleX/scaleY.
enum AnnotationRenderer {
    static let ciContext = CIContext()

    /// Draws all annotations into the target `CGContext` at pixel resolution.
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

    /// Previews annotations directly in NSView's `draw(_:)` (vectors use point coordinates; effect regions share
    /// CoreImage parameters).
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
        if case .highlighter = item.kind {
            // Apply opacity to the highlighter inside a transparency layer to avoid double multiplication fading.
        } else if AnnotationEditing.tool(for: item).usesOpacity, item.opacity < 0.999 {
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
        if drawStrokeVectorItem(item, mapPoint: mapPoint, avgScale: avgScale, in: context) {
            return
        }
        switch item.kind {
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

    private static func drawStrokeVectorItem(
        _ item: AnnotationItem,
        mapPoint: (CGPoint) -> CGPoint,
        avgScale: CGFloat,
        in context: CGContext
    ) -> Bool {
        switch item.kind {
        case let .line(start, end):
            AnnotationVectorDrawer.drawLine(
                from: mapPoint(start),
                to: mapPoint(end),
                color: item.color.cgColor,
                lineWidth: item.lineWidth * avgScale,
                lineStyle: item.lineStyle,
                scale: avgScale,
                in: context
            )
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
        case let .highlighter(points):
            AnnotationVectorDrawer.drawHighlighter(
                points: points.map(mapPoint),
                color: item.color.cgColor,
                lineWidth: AnnotationEditing.highlighterWidth(for: item.lineWidth) * avgScale,
                opacity: item.opacity,
                in: context
            )
        default:
            return false
        }
        return true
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
        let scaled = scaleRect(rect, scaleX: scale.width, scaleY: scale.height)
        context.saveGState()
        if item.isFilled {
            context.setFillColor(item.color.cgColor)
            if isEllipse {
                context.fillEllipse(in: scaled)
            } else if let cornerRadius, cornerRadius > 0 {
                let maxRadius = min(scaled.width, scaled.height) / 2
                let radius = min(cornerRadius * avgScale, maxRadius)
                context.addPath(CGPath(roundedRect: scaled, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.fillPath()
            } else {
                context.fill(scaled)
            }
        } else {
            let scaledWidth = item.lineWidth * avgScale
            context.setStrokeColor(item.color.cgColor)
            context.setLineWidth(scaledWidth)
            AnnotationVectorDrawer.applyLineDash(item.lineStyle, lineWidth: scaledWidth, scale: avgScale, in: context)
            if isEllipse {
                context.strokeEllipse(in: scaled)
            } else if let cornerRadius, cornerRadius > 0 {
                let maxRadius = min(scaled.width, scaled.height) / 2
                let radius = min(cornerRadius * avgScale, maxRadius)
                context.addPath(CGPath(roundedRect: scaled, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.strokePath()
            } else {
                context.setLineJoin(.round)
                context.stroke(scaled)
            }
        }
        context.restoreGState()
    }

    struct MagnifierDrawSpec {
        let sourceRect: CGRect
        let targetRect: CGRect
        let shape: MagnifierShape
        let showBorder: Bool
        let showConnector: Bool
        let borderColor: CGColor
    }

    static func scaleRect(_ rect: CGRect, scaleX: CGFloat, scaleY: CGFloat) -> CGRect {
        let standardized = rect.standardized
        return CGRect(
            x: standardized.minX * scaleX,
            y: standardized.minY * scaleY,
            width: standardized.width * scaleX,
            height: standardized.height * scaleY
        )
    }
}
