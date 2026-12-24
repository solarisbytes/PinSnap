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

/// 选区纯几何计算：坐标均为屏幕局部 AppKit point（左下原点）。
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

    /// 将尺寸标签放在选区上方或下方，并保证不超出可视区域。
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
            // 上下都放不下时贴住上边缘内侧，再整体 clamp。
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
        for (handle, center) in handleCenters(for: rect).sorted(by: { $0.key.sortOrder < $1.key.sortOrder }) {
            let dx = abs(point.x - center.x)
            let dy = abs(point.y - center.y)
            if dx <= hitRadius, dy <= hitRadius {
                return handle
            }
        }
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

private extension SelectionHandle {
    var sortOrder: Int {
        SelectionHandle.allCases.firstIndex(of: self) ?? 0
    }
}
