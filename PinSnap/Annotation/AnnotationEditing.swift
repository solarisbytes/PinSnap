import AppKit
import CoreGraphics
import Foundation

enum AnnotationControlHandle: Equatable, Sendable {
    case rectHandle(SelectionHandle)
    case lineStart
    case lineEnd
    case arrowStart
    case arrowEnd
    case magnifierSource
}

/// Pure geometry calculations for annotation re-editing (all in the original screenshot's local AppKit point coordinate
/// space for unit testing).
enum AnnotationEditing {
    static let defaultStepRadius: CGFloat = 14
    static let defaultRoundedCornerRadius: CGFloat = 10
    static let defaultMagnifierFactor: CGFloat = 2.0

    static func highlighterWidth(for lineWidth: CGFloat) -> CGFloat {
        max(10, lineWidth * 3.5)
    }

    static func tool(for item: AnnotationItem) -> AnnotationTool {
        if let shape = shapeTool(for: item.kind) { return shape }
        return switch item.kind {
        case .line: .line
        case .arrow: .arrow
        case .freehand: .freehand
        case .highlighter: .highlighter
        case .text: .text
        case .stepCounter: .stepCounter
        case .magnifier: .magnifier
        default: .select
        }
    }

    private static func shapeTool(for kind: AnnotationKind) -> AnnotationTool? {
        switch kind {
        case .rectangle: .rectangle
        case .roundedRectangle: .roundedRectangle
        case .ellipse: .ellipse
        case .mosaic: .mosaic
        case .blur: .blur
        default: nil
        }
    }

    static func boundingRect(for item: AnnotationItem) -> CGRect {
        switch item.kind {
        case let .rectangle(rect), let .roundedRectangle(rect, _), let .ellipse(rect),
             let .mosaic(rect), let .blur(rect):
            return rect.standardized
        case let .line(start, end):
            let pad = max(4, item.lineWidth / 2 + 2)
            return CGRect(
                x: min(start.x, end.x) - pad,
                y: min(start.y, end.y) - pad,
                width: abs(end.x - start.x) + pad * 2,
                height: abs(end.y - start.y) + pad * 2
            )
        case let .arrow(start, end):
            let basePad = max(8, item.lineWidth * 2)
            let pad: CGFloat = if item.arrowStyle == .tapered {
                max(basePad, TaperedArrowGeometry.metrics(
                    forLength: hypot(end.x - start.x, end.y - start.y),
                    lineWidth: item.lineWidth
                ).headWidth / 2 + 2)
            } else {
                basePad
            }
            return CGRect(
                x: min(start.x, end.x) - pad,
                y: min(start.y, end.y) - pad,
                width: abs(end.x - start.x) + pad * 2,
                height: abs(end.y - start.y) + pad * 2
            )
        case let .freehand(points):
            return pointsBounds(points, pad: max(4, item.lineWidth / 2))
        case let .highlighter(points):
            return pointsBounds(points, pad: highlighterWidth(for: item.lineWidth) / 2)
        case let .text(origin, content, fontSize):
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            ]
            let measured = (content as NSString).size(withAttributes: attributes)
            let width = max(fontSize, ceil(measured.width) + 2)
            let height = max(fontSize * 1.2, ceil(measured.height) + 2)
            let base = CGRect(origin: origin, size: CGSize(width: width, height: height))
            return item.textStyle.backgroundColor != nil ? base.insetBy(dx: -5, dy: -2.5) : base
        case let .stepCounter(center, _, radius):
            return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        case let .magnifier(_, targetRect, _, _, _, _):
            return targetRect.standardized
        }
    }

    static func pointsBounds(_ points: [CGPoint], pad: CGFloat) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX - pad, y: minY - pad, width: maxX - minX + pad * 2, height: maxY - minY + pad * 2)
    }

    static func hitTest(
        point: CGPoint,
        in annotations: [AnnotationItem],
        tolerance: CGFloat = 6
    ) -> UUID? {
        for item in annotations.reversed() where matches(point: point, item: item, tolerance: tolerance) {
            return item.id
        }
        return nil
    }

    private static func matches(point: CGPoint, item: AnnotationItem, tolerance: CGFloat) -> Bool {
        switch item.kind {
        case let .rectangle(rect), let .roundedRectangle(rect, _), let .ellipse(rect),
             let .mosaic(rect), let .blur(rect):
            return rect.standardized.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case let .line(start, end):
            let threshold = max(tolerance, item.lineWidth / 2 + 4)
            return distance(from: point, toSegmentFrom: start, to: end) <= threshold
        case let .arrow(start, end):
            if item.arrowStyle == .tapered {
                let shape = TaperedArrowGeometry.shape(start: start, end: end, lineWidth: item.lineWidth)
                if let shape {
                    return TaperedArrowGeometry.contains(point: point, shape: shape, tolerance: tolerance)
                }
            }
            let threshold = max(tolerance, item.lineWidth / 2 + 4)
            return distance(from: point, toSegmentFrom: start, to: end) <= threshold
        case let .freehand(points):
            return matchesPolyline(point: point, points: points, threshold: max(tolerance, item.lineWidth / 2 + 4))
        case let .highlighter(points):
            let width = highlighterWidth(for: item.lineWidth)
            return matchesPolyline(point: point, points: points, threshold: max(tolerance, width / 2 + 2))
        case .text:
            return boundingRect(for: item).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case let .stepCounter(center, _, radius):
            return hypot(point.x - center.x, point.y - center.y) <= radius + tolerance
        case let .magnifier(sourceRect, targetRect, _, _, _, _):
            return targetRect.standardized.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
                || sourceRect.standardized.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    private static func matchesPolyline(point: CGPoint, points: [CGPoint], threshold: CGFloat) -> Bool {
        guard let first = points.first else { return false }
        if points.count == 1 {
            return hypot(point.x - first.x, point.y - first.y) <= threshold
        }
        return points.indices.dropFirst().contains { index in
            distance(from: point, toSegmentFrom: points[index - 1], to: points[index]) <= threshold
        }
    }

    static func handles(for item: AnnotationItem) -> [(handle: AnnotationControlHandle, point: CGPoint)] {
        switch item.kind {
        case let .rectangle(rect), let .roundedRectangle(rect, _), let .ellipse(rect),
             let .mosaic(rect), let .blur(rect):
            let centers = SelectionGeometry.handleCenters(for: rect.standardized)
            return SelectionHandle.allCases.compactMap { handle in
                centers[handle].map { (.rectHandle(handle), $0) }
            }
        case let .line(start, end):
            return [(.lineStart, start), (.lineEnd, end)]
        case let .arrow(start, end):
            return [(.arrowStart, start), (.arrowEnd, end)]
        case let .magnifier(sourceRect, targetRect, _, _, _, _):
            let centers = SelectionGeometry.handleCenters(for: targetRect.standardized)
            var result = SelectionHandle.allCases.compactMap { handle in
                centers[handle].map { (AnnotationControlHandle.rectHandle(handle), $0) }
            }
            result.append((.magnifierSource, CGPoint(x: sourceRect.midX, y: sourceRect.midY)))
            return result
        case .freehand, .highlighter:
            let centers = SelectionGeometry.handleCenters(for: boundingRect(for: item).standardized)
            let cornerHandles: [SelectionHandle] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
            return cornerHandles.compactMap { handle in
                centers[handle].map { (AnnotationControlHandle.rectHandle(handle), $0) }
            }
        case .text, .stepCounter:
            return []
        }
    }

    static func hitTestHandle(
        at point: CGPoint,
        for item: AnnotationItem,
        hitRadius: CGFloat = 7
    ) -> AnnotationControlHandle? {
        for entry in handles(for: item) where hypot(point.x - entry.point.x, point.y - entry.point.y) <= hitRadius {
            return entry.handle
        }
        return nil
    }

    static func moved(_ item: AnnotationItem, by delta: CGPoint, in bounds: CGRect) -> AnnotationItem {
        if let rectMoved = movedRectKind(item.kind, by: delta, in: bounds) {
            return clone(item, kind: rectMoved)
        }
        return clone(item, kind: movedNonRectKind(item.kind, by: delta, in: bounds))
    }

    private static func movedRectKind(_ kind: AnnotationKind, by delta: CGPoint, in bounds: CGRect) -> AnnotationKind? {
        switch kind {
        case let .rectangle(rect): .rectangle(rect: moveRect(rect, by: delta, in: bounds))
        case let .roundedRectangle(rect, radius):
            .roundedRectangle(rect: moveRect(rect, by: delta, in: bounds), cornerRadius: radius)
        case let .ellipse(rect): .ellipse(rect: moveRect(rect, by: delta, in: bounds))
        case let .mosaic(rect): .mosaic(rect: moveRect(rect, by: delta, in: bounds))
        case let .blur(rect): .blur(rect: moveRect(rect, by: delta, in: bounds))
        default: nil
        }
    }

    private static func movedNonRectKind(
        _ kind: AnnotationKind,
        by delta: CGPoint,
        in bounds: CGRect
    ) -> AnnotationKind {
        switch kind {
        case let .line(start, end):
            let clamped = clampedDelta(delta, forPoints: [start, end], in: bounds)
            return .line(
                start: CGPoint(x: start.x + clamped.x, y: start.y + clamped.y),
                end: CGPoint(x: end.x + clamped.x, y: end.y + clamped.y)
            )
        case let .arrow(start, end):
            let clamped = clampedDelta(delta, forPoints: [start, end], in: bounds)
            return .arrow(
                start: CGPoint(x: start.x + clamped.x, y: start.y + clamped.y),
                end: CGPoint(x: end.x + clamped.x, y: end.y + clamped.y)
            )
        case let .freehand(points):
            let clamped = clampedDelta(delta, forPoints: points, in: bounds)
            return .freehand(points: points.map { CGPoint(x: $0.x + clamped.x, y: $0.y + clamped.y) })
        case let .highlighter(points):
            let clamped = clampedDelta(delta, forPoints: points, in: bounds)
            return .highlighter(points: points.map { CGPoint(x: $0.x + clamped.x, y: $0.y + clamped.y) })
        case let .text(origin, content, fontSize):
            return .text(origin: movePoint(origin, by: delta, in: bounds), content: content, fontSize: fontSize)
        case let .stepCounter(center, number, radius):
            return .stepCounter(center: movePoint(center, by: delta, in: bounds), number: number, radius: radius)
        case let .magnifier(sourceRect, targetRect, magnification, shape, showBorder, showConnector):
            let combined = sourceRect.union(targetRect)
            let minDX = bounds.minX - combined.minX
            let maxDX = bounds.maxX - combined.maxX
            let minDY = bounds.minY - combined.minY
            let maxDY = bounds.maxY - combined.maxY
            let clampedX = minDX <= maxDX ? min(max(delta.x, minDX), maxDX) : 0
            let clampedY = minDY <= maxDY ? min(max(delta.y, minDY), maxDY) : 0
            return .magnifier(
                sourceRect: sourceRect.offsetBy(dx: clampedX, dy: clampedY),
                targetRect: targetRect.offsetBy(dx: clampedX, dy: clampedY),
                magnification: magnification,
                shape: shape,
                showBorder: showBorder,
                showConnector: showConnector
            )
        default:
            return kind
        }
    }

    private static func moveRect(_ rect: CGRect, by delta: CGPoint, in bounds: CGRect) -> CGRect {
        SelectionGeometry.move(
            rect: rect,
            proposedOrigin: CGPoint(x: rect.minX + delta.x, y: rect.minY + delta.y),
            in: bounds
        )
    }

    private static func clampedDelta(_ delta: CGPoint, forPoints points: [CGPoint], in bounds: CGRect) -> CGPoint {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        let clampedX = min(max(delta.x, bounds.minX - minX), bounds.maxX - maxX)
        let clampedY = min(max(delta.y, bounds.minY - minY), bounds.maxY - maxY)
        return CGPoint(x: clampedX, y: clampedY)
    }

    private static func movePoint(_ point: CGPoint, by delta: CGPoint, in bounds: CGRect) -> CGPoint {
        SelectionGeometry.clamp(
            point: CGPoint(x: point.x + delta.x, y: point.y + delta.y),
            to: bounds
        )
    }

    static func distance(from point: CGPoint, toSegmentFrom start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let projection = min(max(((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared, 0), 1)
        let projX = start.x + projection * dx
        let projY = start.y + projection * dy
        return hypot(point.x - projX, point.y - projY)
    }
}
