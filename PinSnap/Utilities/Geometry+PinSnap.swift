import CoreGraphics

enum SelectionHandle: CaseIterable, Sendable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
}

enum SelectionAspectRatio: String, CaseIterable, Sendable {
    case free
    case square
    case fourThree
    case sixteenNine

    var ratio: CGFloat? {
        switch self {
        case .free: nil
        case .square: 1.0
        case .fourThree: 4.0 / 3.0
        case .sixteenNine: 16.0 / 9.0
        }
    }

    var displayTitle: String {
        switch self {
        case .free: L10n.tr("toolbar.aspect.free")
        case .square: "1:1"
        case .fourThree: "4:3"
        case .sixteenNine: "16:9"
        }
    }
}

enum SizeDisplayUnit: String, CaseIterable, Sendable {
    case px
    case pt

    var toggled: SizeDisplayUnit {
        self == .px ? .pt : .px
    }
}

/// Pure selection geometry: coordinates are screen-local AppKit points (bottom-left origin).
enum SelectionGeometry {
    static func makeRect(
        from start: CGPoint,
        to current: CGPoint,
        in bounds: CGRect
    ) -> CGRect {
        let clampedStart = clamp(point: start, to: bounds)
        let clampedCurrent = clamp(point: current, to: bounds)
        return CGRect(
            x: min(clampedStart.x, clampedCurrent.x),
            y: min(clampedStart.y, clampedCurrent.y),
            width: abs(clampedCurrent.x - clampedStart.x),
            height: abs(clampedCurrent.y - clampedStart.y)
        )
        .intersection(bounds)
    }

    static func move(
        rect: CGRect,
        proposedOrigin: CGPoint,
        in bounds: CGRect
    ) -> CGRect {
        var result = rect.standardized
        result.origin.x = min(max(proposedOrigin.x, bounds.minX), max(bounds.minX, bounds.maxX - result.width))
        result.origin.y = min(max(proposedOrigin.y, bounds.minY), max(bounds.minY, bounds.maxY - result.height))
        return result
    }

    static func resize(
        rect: CGRect,
        handle: SelectionHandle,
        to point: CGPoint,
        in bounds: CGRect,
        minSize: CGSize
    ) -> CGRect {
        let targetPoint = clamp(point: point, to: bounds)
        var minX = rect.minX
        var maxX = rect.maxX
        var minY = rect.minY
        var maxY = rect.maxY

        switch handle {
        case .topLeft:
            minX = min(targetPoint.x, maxX - minSize.width)
            maxY = max(targetPoint.y, minY + minSize.height)
        case .top:
            maxY = max(targetPoint.y, minY + minSize.height)
        case .topRight:
            maxX = max(targetPoint.x, minX + minSize.width)
            maxY = max(targetPoint.y, minY + minSize.height)
        case .right:
            maxX = max(targetPoint.x, minX + minSize.width)
        case .bottomRight:
            maxX = max(targetPoint.x, minX + minSize.width)
            minY = min(targetPoint.y, maxY - minSize.height)
        case .bottom:
            minY = min(targetPoint.y, maxY - minSize.height)
        case .bottomLeft:
            minX = min(targetPoint.x, maxX - minSize.width)
            minY = min(targetPoint.y, maxY - minSize.height)
        case .left:
            minX = min(targetPoint.x, maxX - minSize.width)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(bounds)
    }

    /// Resizes the selection with a locked aspect ratio, clamps within bounds, and keeps the anchor point fixed.
    static func resize( // swiftlint:disable:this function_parameter_count
        rect: CGRect,
        handle: SelectionHandle,
        to point: CGPoint,
        in bounds: CGRect,
        minSize: CGSize,
        aspectRatio: SelectionAspectRatio
    ) -> CGRect {
        guard let targetRatio = aspectRatio.ratio, targetRatio > 0 else {
            return resize(rect: rect, handle: handle, to: point, in: bounds, minSize: minSize)
        }
        let targetPoint = clamp(point: point, to: bounds)
        let anchor = resizeAnchor(for: handle, in: rect)
        let proposedW = proposedRatioWidth(
            handle: handle,
            anchor: anchor,
            target: targetPoint,
            minSize: minSize,
            ratio: targetRatio
        )
        let maxAvail = maxAvailableExtent(for: handle, anchor: anchor, in: bounds)
        let maxAllowedW = max(0, min(maxAvail.width, maxAvail.height * targetRatio))
        let minRequiredW = max(minSize.width, minSize.height * targetRatio)
        let finalW = min(max(proposedW, minRequiredW), maxAllowedW)
        let finalH = finalW / targetRatio
        return anchoredRect(for: handle, anchor: anchor, size: CGSize(width: finalW, height: finalH))
            .intersection(bounds)
    }

    private static func resizeAnchor(for handle: SelectionHandle, in rect: CGRect) -> CGPoint {
        let anchorX: CGFloat = switch handle {
        case .topLeft, .left, .bottomLeft: rect.maxX
        case .topRight, .right, .bottomRight: rect.minX
        case .top, .bottom: rect.midX
        }
        let anchorY: CGFloat = switch handle {
        case .bottomLeft, .bottom, .bottomRight: rect.maxY
        case .topLeft, .top, .topRight: rect.minY
        case .left, .right: rect.midY
        }
        return CGPoint(x: anchorX, y: anchorY)
    }

    private static func proposedRatioWidth(
        handle: SelectionHandle,
        anchor: CGPoint,
        target: CGPoint,
        minSize: CGSize,
        ratio: CGFloat
    ) -> CGFloat {
        let dirX: CGFloat = switch handle {
        case .topLeft, .left, .bottomLeft: anchor.x - target.x
        case .topRight, .right, .bottomRight: target.x - anchor.x
        case .top, .bottom: 0
        }
        let dirY: CGFloat = switch handle {
        case .bottomLeft, .bottom, .bottomRight: anchor.y - target.y
        case .topLeft, .top, .topRight: target.y - anchor.y
        case .left, .right: 0
        }
        let clampedX = max(0, dirX)
        let clampedY = max(0, dirY)
        let minRequiredW = max(minSize.width, minSize.height * ratio)
        if handle == .left || handle == .right {
            return max(clampedX, minRequiredW)
        }
        if handle == .top || handle == .bottom {
            return max(max(clampedY, minSize.height) * ratio, minRequiredW)
        }
        let candidateW = max(clampedX, minRequiredW)
        let candidateH = max(clampedY, minSize.height)
        return candidateW / candidateH >= ratio ? candidateW : candidateH * ratio
    }

    private static func maxAvailableExtent(
        for handle: SelectionHandle,
        anchor: CGPoint,
        in bounds: CGRect
    ) -> CGSize {
        let width: CGFloat = switch handle {
        case .topLeft, .left, .bottomLeft: anchor.x - bounds.minX
        case .topRight, .right, .bottomRight: bounds.maxX - anchor.x
        case .top, .bottom: min(anchor.x - bounds.minX, bounds.maxX - anchor.x) * 2
        }
        let height: CGFloat = switch handle {
        case .bottomLeft, .bottom, .bottomRight: anchor.y - bounds.minY
        case .topLeft, .top, .topRight: bounds.maxY - anchor.y
        case .left, .right: min(anchor.y - bounds.minY, bounds.maxY - anchor.y) * 2
        }
        return CGSize(width: width, height: height)
    }

    private static func anchoredRect(for handle: SelectionHandle, anchor: CGPoint, size: CGSize) -> CGRect {
        let minX: CGFloat = switch handle {
        case .topLeft, .left, .bottomLeft: anchor.x - size.width
        case .topRight, .right, .bottomRight: anchor.x
        case .top, .bottom: anchor.x - size.width / 2
        }
        let minY: CGFloat = switch handle {
        case .bottomLeft, .bottom, .bottomRight: anchor.y - size.height
        case .topLeft, .top, .topRight: anchor.y
        case .left, .right: anchor.y - size.height / 2
        }
        return CGRect(x: minX, y: minY, width: size.width, height: size.height)
    }

    /// Resizes the selection to the exact target point size, keeping the center fixed when possible and clamping within
    /// bounds and minSize.
    static func resizedToSize(
        rect: CGRect,
        targetSize: CGSize,
        in bounds: CGRect,
        minSize: CGSize = CGSize(width: 2, height: 2),
        pixelScale: CGSize? = nil
    ) -> CGRect {
        let clampedWidth = min(max(targetSize.width, minSize.width), bounds.width)
        let clampedHeight = min(max(targetSize.height, minSize.height), bounds.height)
        var proposedOrigin = CGPoint(
            x: rect.midX - clampedWidth / 2,
            y: rect.midY - clampedHeight / 2
        )
        if let pixelScale, pixelScale.width > 0, pixelScale.height > 0 {
            proposedOrigin.x = (proposedOrigin.x * pixelScale.width).rounded() / pixelScale.width
            proposedOrigin.y = (proposedOrigin.y * pixelScale.height).rounded() / pixelScale.height
        }
        return move(
            rect: CGRect(origin: .zero, size: CGSize(width: clampedWidth, height: clampedHeight)),
            proposedOrigin: proposedOrigin,
            in: bounds
        )
    }

    /// Places the size label above or below the selection while keeping it within the visible area.
    static func labelFrame(
        labelSize: CGSize,
        near selection: CGRect,
        in bounds: CGRect,
        spacing: CGFloat = 8,
        padding: CGFloat = 4
    ) -> CGRect {
        let margin = padding
        var originY = selection.maxY + spacing
        if originY + labelSize.height > bounds.maxY - margin {
            originY = selection.minY - spacing - labelSize.height
        }
        if originY < bounds.minY + margin {
            // If neither above nor below fits, align inside the top edge, then clamp the whole label.
            originY = bounds.maxY - labelSize.height - margin
        }
        originY = min(
            max(originY, bounds.minY + margin),
            max(bounds.minY + margin, bounds.maxY - labelSize.height - margin)
        )
        let originX = min(
            max(selection.minX, bounds.minX + margin),
            max(bounds.minX + margin, bounds.maxX - labelSize.width - margin)
        )
        return CGRect(origin: CGPoint(x: originX, y: originY), size: labelSize)
    }

    static func handleCenters(for rect: CGRect) -> [SelectionHandle: CGPoint] {
        [
            .topLeft: CGPoint(x: rect.minX, y: rect.maxY),
            .top: CGPoint(x: rect.midX, y: rect.maxY),
            .topRight: CGPoint(x: rect.maxX, y: rect.maxY),
            .right: CGPoint(x: rect.maxX, y: rect.midY),
            .bottomRight: CGPoint(x: rect.maxX, y: rect.minY),
            .bottom: CGPoint(x: rect.midX, y: rect.minY),
            .bottomLeft: CGPoint(x: rect.minX, y: rect.minY),
            .left: CGPoint(x: rect.minX, y: rect.midY)
        ]
    }

    static func hitTestHandle(
        at point: CGPoint,
        in rect: CGRect,
        hitRadius: CGFloat = 6
    ) -> SelectionHandle? {
        // Keep the full hitRadius outside and shrink the inner region proportionally to the selection size so small
        // selections do not lose their center to border hit areas, which would break dragging or double-clicking.
        let innerX = min(hitRadius, rect.width * 0.25)
        let innerY = min(hitRadius, rect.height * 0.25)
        let withinX = point.x >= rect.minX - hitRadius && point.x <= rect.maxX + hitRadius
        let withinY = point.y >= rect.minY - hitRadius && point.y <= rect.maxY + hitRadius
        let nearLeft = point.x >= rect.minX - hitRadius && point.x <= rect.minX + innerX
        let nearRight = point.x >= rect.maxX - innerX && point.x <= rect.maxX + hitRadius
        let nearBottom = point.y >= rect.minY - hitRadius && point.y <= rect.minY + innerY
        let nearTop = point.y >= rect.maxY - innerY && point.y <= rect.maxY + hitRadius

        if nearLeft, nearTop { return .topLeft }
        if nearRight, nearTop { return .topRight }
        if nearRight, nearBottom { return .bottomRight }
        if nearLeft, nearBottom { return .bottomLeft }
        if withinX, nearTop { return .top }
        if withinX, nearBottom { return .bottom }
        if withinY, nearLeft { return .left }
        if withinY, nearRight { return .right }
        return nil
    }

    static func screenFrame(containing point: CGPoint, in frames: [CGRect]) -> CGRect? {
        frames.first { $0.contains(point) }
    }

    static func clamp(point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }
}
