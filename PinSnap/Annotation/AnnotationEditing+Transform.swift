import AppKit
import CoreGraphics
import Foundation

extension AnnotationEditing {
    static func resized(
        _ item: AnnotationItem,
        handle: AnnotationControlHandle,
        to point: CGPoint,
        in bounds: CGRect,
        minSize: CGSize = CGSize(width: 4, height: 4),
        lockAspectRatio: Bool = false
    ) -> AnnotationItem {
        let clamped = SelectionGeometry.clamp(point: point, to: bounds)
        if let pointKind = resizedPointKind(
            item,
            handle: handle,
            to: clamped,
            in: bounds,
            minSize: minSize,
            lockAspectRatio: lockAspectRatio
        ) {
            return clone(item, kind: pointKind)
        }
        if let rectKind = resizedRectKind(
            item.kind,
            handle: handle,
            to: clamped,
            in: bounds,
            minSize: minSize,
            lockAspectRatio: lockAspectRatio
        ) {
            return clone(item, kind: rectKind)
        }
        return clone(
            item,
            kind: resizedLinearOrMagnifierKind(item.kind, handle: handle, to: clamped, in: bounds)
        )
    }

    private static func resizedLinearOrMagnifierKind(
        _ kind: AnnotationKind,
        handle: AnnotationControlHandle,
        to clamped: CGPoint,
        in bounds: CGRect
    ) -> AnnotationKind {
        switch (kind, handle) {
        case let (.line(_, end), .lineStart):
            .line(start: clamped, end: end)
        case let (.line(start, _), .lineEnd):
            .line(start: start, end: clamped)
        case let (.arrow(_, end), .arrowStart):
            .arrow(start: clamped, end: end)
        case let (.arrow(start, _), .arrowEnd):
            .arrow(start: start, end: clamped)
        case let (.magnifier(sourceRect, targetRect, mag, shape, showBorder, showConnector), .rectHandle(rectHandle)):
            resizedMagnifierTarget(
                sourceRect: sourceRect,
                targetRect: targetRect,
                magnification: mag,
                shape: shape,
                showBorder: showBorder,
                showConnector: showConnector,
                handle: rectHandle,
                to: clamped,
                in: bounds
            )
        case let (.magnifier(sourceRect, targetRect, mag, shape, showBorder, showConnector), .magnifierSource):
            .magnifier(
                sourceRect: movedSourceRect(sourceRect, centerTo: clamped, in: bounds),
                targetRect: targetRect,
                magnification: mag,
                shape: shape,
                showBorder: showBorder,
                showConnector: showConnector
            )
        default:
            kind
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func resizedRectKind(
        _ kind: AnnotationKind,
        handle: AnnotationControlHandle,
        to point: CGPoint,
        in bounds: CGRect,
        minSize: CGSize,
        lockAspectRatio: Bool
    ) -> AnnotationKind? {
        guard case let .rectHandle(rectHandle) = handle else { return nil }
        let aspect: SelectionAspectRatio = lockAspectRatio ? .square : .free
        let resize = { (rect: CGRect) in
            SelectionGeometry.resize(
                rect: rect.standardized,
                handle: rectHandle,
                to: point,
                in: bounds,
                minSize: minSize,
                aspectRatio: aspect
            )
        }
        switch kind {
        case let .rectangle(rect): return .rectangle(rect: resize(rect))
        case let .roundedRectangle(rect, radius): return .roundedRectangle(rect: resize(rect), cornerRadius: radius)
        case let .ellipse(rect): return .ellipse(rect: resize(rect))
        case let .mosaic(rect): return .mosaic(rect: resize(rect))
        case let .blur(rect): return .blur(rect: resize(rect))
        default: return nil
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func resizedMagnifierTarget(
        sourceRect: CGRect,
        targetRect: CGRect,
        magnification: CGFloat,
        shape: MagnifierShape,
        showBorder: Bool,
        showConnector: Bool,
        handle: SelectionHandle,
        to point: CGPoint,
        in bounds: CGRect
    ) -> AnnotationKind {
        let newTarget = SelectionGeometry.resize(
            rect: targetRect.standardized,
            handle: handle,
            to: point,
            in: bounds,
            minSize: CGSize(width: 40, height: 40)
        )
        let clampedMag = min(max(magnification, 1.5), 4.0)
        let newSourceSize = CGSize(
            width: max(8, newTarget.width / clampedMag),
            height: max(8, newTarget.height / clampedMag)
        )
        let newSource = movedSourceRect(
            CGRect(origin: .zero, size: newSourceSize),
            centerTo: CGPoint(x: sourceRect.midX, y: sourceRect.midY),
            in: bounds
        )
        return .magnifier(
            sourceRect: newSource,
            targetRect: newTarget,
            magnification: clampedMag,
            shape: shape,
            showBorder: showBorder,
            showConnector: showConnector
        )
    }

    private static func movedSourceRect(_ rect: CGRect, centerTo center: CGPoint, in bounds: CGRect) -> CGRect {
        let proposed = CGPoint(x: center.x - rect.width / 2, y: center.y - rect.height / 2)
        return SelectionGeometry.move(rect: rect, proposedOrigin: proposed, in: bounds)
    }

    static func updatedMagnifier(
        _ item: AnnotationItem,
        magnification: CGFloat? = nil,
        shape: MagnifierShape? = nil,
        showBorder: Bool? = nil,
        showConnector: Bool? = nil,
        in bounds: CGRect
    ) -> AnnotationItem {
        guard case let .magnifier(sourceRect, targetRect, currentMag, currentShape, currentBorder, currentConn) =
            item.kind
        else { return item }
        let nextMag = min(max(magnification ?? currentMag, 1.5), 4.0)
        let nextSourceSize = CGSize(
            width: max(8, targetRect.width / nextMag),
            height: max(8, targetRect.height / nextMag)
        )
        let nextSource = movedSourceRect(
            CGRect(origin: .zero, size: nextSourceSize),
            centerTo: CGPoint(x: sourceRect.midX, y: sourceRect.midY),
            in: bounds
        )
        return clone(
            item,
            kind: .magnifier(
                sourceRect: nextSource,
                targetRect: targetRect,
                magnification: nextMag,
                shape: shape ?? currentShape,
                showBorder: showBorder ?? currentBorder,
                showConnector: showConnector ?? currentConn
            )
        )
    }

    static func updatedStyle(
        _ item: AnnotationItem,
        color: SRGBColor? = nil,
        lineWidth: CGFloat? = nil,
        fontSize: CGFloat? = nil,
        opacity: CGFloat? = nil,
        lineStyle: AnnotationLineStyle? = nil,
        arrowStyle: AnnotationArrowStyle? = nil,
        textStyle: AnnotationTextStyle? = nil,
        isFilled: Bool? = nil
    ) -> AnnotationItem {
        let updatedKind: AnnotationKind = if case let .text(origin, content, _) = item.kind, let fontSize {
            .text(origin: origin, content: content, fontSize: fontSize)
        } else {
            item.kind
        }
        return AnnotationItem(
            id: item.id,
            kind: updatedKind,
            color: color ?? item.color,
            lineWidth: lineWidth ?? item.lineWidth,
            opacity: opacity ?? item.opacity,
            lineStyle: lineStyle ?? item.lineStyle,
            arrowStyle: arrowStyle ?? item.arrowStyle,
            textStyle: textStyle ?? item.textStyle,
            isFilled: isFilled ?? item.isFilled
        )
    }

    static func updatedText(_ item: AnnotationItem, content: String) -> AnnotationItem {
        guard case let .text(origin, _, fontSize) = item.kind else { return item }
        return clone(item, kind: .text(origin: origin, content: content, fontSize: fontSize))
    }

    /// Translates an annotation without boundary clipping (used for history relative-coordinate normalization and
    /// replay mapping).
    static func translated(_ item: AnnotationItem, by delta: CGPoint) -> AnnotationItem {
        scaledAndTranslated(item, scaleX: 1, scaleY: 1, offset: delta)
    }

    /// Scales and translates an annotation (used to replay history annotations across resolutions or in a downscaled
    /// container).
    static func scaledAndTranslated(
        _ item: AnnotationItem,
        scaleX: CGFloat,
        scaleY: CGFloat,
        offset: CGPoint
    ) -> AnnotationItem {
        let mapPoint = { (point: CGPoint) in
            CGPoint(x: point.x * scaleX + offset.x, y: point.y * scaleY + offset.y)
        }
        let mapRect = { (rect: CGRect) in
            CGRect(
                x: rect.minX * scaleX + offset.x,
                y: rect.minY * scaleY + offset.y,
                width: rect.width * scaleX,
                height: rect.height * scaleY
            )
        }
        let avgScale = (scaleX + scaleY) / 2
        if let rectKind = scaledRectKind(item.kind, mapRect: mapRect, avgScale: avgScale) {
            return clone(item, kind: rectKind)
        }
        return clone(item, kind: scaledVectorKind(item.kind, mapPoint: mapPoint, mapRect: mapRect, avgScale: avgScale))
    }

    private static func scaledRectKind(
        _ kind: AnnotationKind,
        mapRect: (CGRect) -> CGRect,
        avgScale: CGFloat
    ) -> AnnotationKind? {
        switch kind {
        case let .rectangle(rect): .rectangle(rect: mapRect(rect))
        case let .roundedRectangle(rect, radius): .roundedRectangle(
                rect: mapRect(rect),
                cornerRadius: radius * avgScale
            )
        case let .ellipse(rect): .ellipse(rect: mapRect(rect))
        case let .mosaic(rect): .mosaic(rect: mapRect(rect))
        case let .blur(rect): .blur(rect: mapRect(rect))
        default: nil
        }
    }

    private static func scaledVectorKind(
        _ kind: AnnotationKind,
        mapPoint: (CGPoint) -> CGPoint,
        mapRect: (CGRect) -> CGRect,
        avgScale: CGFloat
    ) -> AnnotationKind {
        switch kind {
        case let .line(start, end): .line(start: mapPoint(start), end: mapPoint(end))
        case let .arrow(start, end): .arrow(start: mapPoint(start), end: mapPoint(end))
        case let .freehand(points): .freehand(points: points.map(mapPoint))
        case let .highlighter(points): .highlighter(points: points.map(mapPoint))
        case let .text(origin, content, fontSize):
            .text(origin: mapPoint(origin), content: content, fontSize: fontSize * avgScale)
        case let .stepCounter(center, number, radius):
            .stepCounter(center: mapPoint(center), number: number, radius: radius * avgScale)
        case let .magnifier(src, target, mag, shape, border, connector):
            .magnifier(
                sourceRect: mapRect(src),
                targetRect: mapRect(target),
                magnification: mag,
                shape: shape,
                showBorder: border,
                showConnector: connector
            )
        default:
            kind
        }
    }

    static func clone(_ item: AnnotationItem, kind: AnnotationKind) -> AnnotationItem {
        AnnotationItem(
            id: item.id,
            kind: kind,
            color: item.color,
            lineWidth: item.lineWidth,
            opacity: item.opacity,
            lineStyle: item.lineStyle,
            arrowStyle: item.arrowStyle,
            textStyle: item.textStyle,
            isFilled: item.isFilled
        )
    }
}
