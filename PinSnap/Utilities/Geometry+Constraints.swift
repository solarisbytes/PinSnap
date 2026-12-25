import CoreGraphics
import Foundation

enum SelectionEdgeDirection: Sendable {
    case left
    case right
    case up
    case down
}

extension SelectionGeometry {
    /// Expands or shrinks the corresponding selection edge and clamps strictly to bounds and minSize, never producing
    /// negative width or height.
    static func adjustEdge( // swiftlint:disable:this function_parameter_count
        rect: CGRect,
        direction: SelectionEdgeDirection,
        shrink: Bool,
        step: CGSize,
        in bounds: CGRect,
        minSize: CGSize
    ) -> CGRect {
        let std = rect.standardized
        let minW = min(max(minSize.width, 0), bounds.width)
        let minH = min(max(minSize.height, 0), bounds.height)
        let stepX = max(0, step.width)
        let stepY = max(0, step.height)

        var minX = std.minX
        var maxX = std.maxX
        var minY = std.minY
        var maxY = std.maxY

        switch direction {
        case .left:
            let proposed = shrink ? minX + stepX : minX - stepX
            minX = min(max(proposed, bounds.minX), maxX - minW)
        case .right:
            let proposed = shrink ? maxX - stepX : maxX + stepX
            maxX = max(min(proposed, bounds.maxX), minX + minW)
        case .up:
            let proposed = shrink ? maxY - stepY : maxY + stepY
            maxY = max(min(proposed, bounds.maxY), minY + minH)
        case .down:
            let proposed = shrink ? minY + stepY : minY - stepY
            minY = min(max(proposed, bounds.minY), maxY - minH)
        }

        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
            .intersection(bounds)
    }

    /// Rectangle drag constraint: when lockSquare is enabled, locks to a square and clamps within bounds.
    static func constrainedRect(
        from start: CGPoint,
        to current: CGPoint,
        in bounds: CGRect,
        lockSquare: Bool
    ) -> CGRect {
        guard lockSquare else {
            return makeRect(from: start, to: current, in: bounds)
        }
        let clampedStart = clamp(point: start, to: bounds)
        let clampedCurrent = clamp(point: current, to: bounds)
        let dx = clampedCurrent.x - clampedStart.x
        let dy = clampedCurrent.y - clampedStart.y
        let signX: CGFloat = dx >= 0 ? 1 : -1
        let signY: CGFloat = dy >= 0 ? 1 : -1
        let maxAvailX = dx >= 0 ? bounds.maxX - clampedStart.x : clampedStart.x - bounds.minX
        let maxAvailY = dy >= 0 ? bounds.maxY - clampedStart.y : clampedStart.y - bounds.minY
        let side = min(max(abs(dx), abs(dy)), maxAvailX, maxAvailY)
        let end = CGPoint(x: clampedStart.x + signX * side, y: clampedStart.y + signY * side)
        return makeRect(from: clampedStart, to: end, in: bounds)
    }

    /// Line/arrow endpoint constraint: when snapAngles is enabled, snaps to multiples of 45° and truncates along the
    /// ray at boundaries to keep the angle exact.
    static func constrainedLineEnd(
        from start: CGPoint,
        to current: CGPoint,
        in bounds: CGRect,
        snapAngles: Bool
    ) -> CGPoint {
        let clampedStart = clamp(point: start, to: bounds)
        let clampedCurrent = clamp(point: current, to: bounds)
        guard snapAngles else { return clampedCurrent }

        let dx = clampedCurrent.x - clampedStart.x
        let dy = clampedCurrent.y - clampedStart.y
        let length = hypot(dx, dy)
        guard length > 0.0001 else { return clampedStart }

        let stepAngle = CGFloat.pi / 4
        let snappedAngle = (atan2(dy, dx) / stepAngle).rounded() * stepAngle
        let dirX = cos(snappedAngle)
        let dirY = sin(snappedAngle)

        var maxT = length
        if dirX > 1e-6 {
            maxT = min(maxT, (bounds.maxX - clampedStart.x) / dirX)
        } else if dirX < -1e-6 {
            maxT = min(maxT, (bounds.minX - clampedStart.x) / dirX)
        }
        if dirY > 1e-6 {
            maxT = min(maxT, (bounds.maxY - clampedStart.y) / dirY)
        } else if dirY < -1e-6 {
            maxT = min(maxT, (bounds.minY - clampedStart.y) / dirY)
        }
        maxT = max(0, maxT)
        return clamp(
            point: CGPoint(x: clampedStart.x + dirX * maxT, y: clampedStart.y + dirY * maxT),
            to: bounds
        )
    }
}
