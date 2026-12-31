import CoreGraphics
import Foundation

struct TaperedArrowMetrics: Equatable, Sendable {
    let headLength: CGFloat
    let headWidth: CGFloat
    let neckWidth: CGFloat
    let tailWidth: CGFloat
}

struct TaperedArrowShape: Equatable, Sendable {
    let tailTop: CGPoint
    let neckTop: CGPoint
    let barbTop: CGPoint
    let tip: CGPoint
    let barbBottom: CGPoint
    let neckBottom: CGPoint
    let tailBottom: CGPoint

    var tailCenter: CGPoint {
        CGPoint(x: (tailTop.x + tailBottom.x) * 0.5, y: (tailTop.y + tailBottom.y) * 0.5)
    }

    var tailRadius: CGFloat {
        hypot(tailTop.x - tailBottom.x, tailTop.y - tailBottom.y) * 0.5
    }

    var hasTailCap: Bool {
        tailRadius > TaperedArrowGeometry.minimumTailCapRadius
    }

    func containsInTailCap(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        hasTailCap && hypot(point.x - tailCenter.x, point.y - tailCenter.y) <= tailRadius + tolerance
    }
}

/// Pure geometry for the WeChat-style tapered solid arrow: thin rounded tail widening toward a sleek capped concave
/// head. Shared by preview, hit-testing, and export.
enum TaperedArrowGeometry {
    static let preferredHeadLengthMin: CGFloat = 22.0
    static let preferredHeadLengthWidthFactor: CGFloat = 6.8
    static let headLengthMaxLengthRatio: CGFloat = 0.48
    static let headWidthRatio: CGFloat = 0.76
    static let neckWidthRatio: CGFloat = 0.38
    static let tailWidthWidthFactor: CGFloat = 0.38
    static let minimumTailWidth: CGFloat = 1.2
    static let minimumTailCapRadius: CGFloat = 0.05
    static let neckForwardRatio: CGFloat = 0.18

    static func metrics(forLength length: CGFloat, lineWidth: CGFloat, scale: CGFloat = 1) -> TaperedArrowMetrics {
        let safeLength = max(0, length)
        let safeWidth = max(0, lineWidth)
        let unit = max(scale, 0)
        let preferredHeadLength = max(preferredHeadLengthMin * unit, preferredHeadLengthWidthFactor * safeWidth)
        let headLength = min(preferredHeadLength, headLengthMaxLengthRatio * safeLength)
        let headWidth = headWidthRatio * headLength
        let neckWidth = neckWidthRatio * headWidth
        let tailWidth = min(max(minimumTailWidth * unit, tailWidthWidthFactor * safeWidth), neckWidth)
        return TaperedArrowMetrics(
            headLength: headLength,
            headWidth: headWidth,
            neckWidth: neckWidth,
            tailWidth: tailWidth
        )
    }

    static func shape(
        start: CGPoint,
        end: CGPoint,
        lineWidth: CGFloat,
        scale: CGFloat = 1
    ) -> TaperedArrowShape? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return nil }
        let ux = dx / length
        let uy = dy / length
        let nx = -uy
        let ny = ux
        let metrics = metrics(forLength: length, lineWidth: lineWidth, scale: scale)
        let barbDistance = length - metrics.headLength
        let neckDistance = length - metrics.headLength * (1 - neckForwardRatio)
        let point: (CGFloat, CGFloat) -> CGPoint = { distance, offset in
            CGPoint(
                x: start.x + ux * distance + nx * offset,
                y: start.y + uy * distance + ny * offset
            )
        }
        return TaperedArrowShape(
            tailTop: point(0, metrics.tailWidth / 2),
            neckTop: point(neckDistance, metrics.neckWidth / 2),
            barbTop: point(barbDistance, metrics.headWidth / 2),
            tip: end,
            barbBottom: point(barbDistance, -metrics.headWidth / 2),
            neckBottom: point(neckDistance, -metrics.neckWidth / 2),
            tailBottom: point(0, -metrics.tailWidth / 2)
        )
    }

    static func contains(point: CGPoint, shape: TaperedArrowShape, tolerance: CGFloat) -> Bool {
        if shape.containsInTailCap(point, tolerance: tolerance) { return true }
        let polygon = [
            shape.tailTop, shape.neckTop, shape.barbTop, shape.tip,
            shape.barbBottom, shape.neckBottom, shape.tailBottom
        ]
        if pointInPolygon(point, polygon: polygon) { return true }
        for index in polygon.indices {
            let next = (index + 1) % polygon.count
            let distance = distanceToSegment(point, from: polygon[index], to: polygon[next])
            if distance <= tolerance { return true }
        }
        return false
    }

    private static func pointInPolygon(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var previous = polygon.count - 1
        for index in polygon.indices {
            let current = polygon[index]
            let prior = polygon[previous]
            if (current.y > point.y) != (prior.y > point.y) {
                let intersectionX = (prior.x - current.x) * (point.y - current.y)
                    / (prior.y - current.y) + current.x
                if point.x < intersectionX { inside.toggle() }
            }
            previous = index
        }
        return inside
    }

    private static func distanceToSegment(_ point: CGPoint, from start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let projection = min(max(((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared, 0), 1)
        return hypot(point.x - (start.x + projection * dx), point.y - (start.y + projection * dy))
    }
}
