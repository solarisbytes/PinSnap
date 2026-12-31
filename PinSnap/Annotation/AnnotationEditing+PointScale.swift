import CoreGraphics

extension AnnotationEditing {
    // swiftlint:disable:next function_parameter_count
    static func resizedPointKind(
        _ item: AnnotationItem,
        handle: AnnotationControlHandle,
        to point: CGPoint,
        in bounds: CGRect,
        minSize: CGSize,
        lockAspectRatio: Bool
    ) -> AnnotationKind? {
        guard case let .rectHandle(rectHandle) = handle else { return nil }
        switch item.kind {
        case let .freehand(points):
            return scaledPointsKind(
                .freehand(points: points),
                item: item,
                rectHandle: rectHandle,
                to: point,
                in: bounds,
                minSize: minSize,
                lockAspectRatio: lockAspectRatio
            )
        case let .highlighter(points):
            return scaledPointsKind(
                .highlighter(points: points),
                item: item,
                rectHandle: rectHandle,
                to: point,
                in: bounds,
                minSize: minSize,
                lockAspectRatio: lockAspectRatio
            )
        default:
            return nil
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func scaledPointsKind(
        _ kind: AnnotationKind,
        item: AnnotationItem,
        rectHandle: SelectionHandle,
        to point: CGPoint,
        in bounds: CGRect,
        minSize: CGSize,
        lockAspectRatio: Bool
    ) -> AnnotationKind? {
        guard let (points, padding) = pointStrokeGeometry(for: kind, item: item) else { return nil }
        let oldRaw = AnnotationEditing.pointsBounds(points, pad: 0)
        guard !oldRaw.isNull else { return nil }
        let oldBounds = oldRaw.insetBy(dx: -padding, dy: -padding)
        let minimumSize = CGSize(
            width: max(minSize.width, padding * 2 + (oldRaw.width > 0.0001 ? 1 : 0)),
            height: max(minSize.height, padding * 2 + (oldRaw.height > 0.0001 ? 1 : 0))
        )
        let newBounds = SelectionGeometry.resize(
            rect: oldBounds,
            handle: rectHandle,
            to: point,
            in: bounds,
            minSize: minimumSize,
            aspectRatio: lockAspectRatio ? .square : .free
        )
        let newRaw = CGRect(
            x: newBounds.minX + padding,
            y: newBounds.minY + padding,
            width: max(0, newBounds.width - padding * 2),
            height: max(0, newBounds.height - padding * 2)
        )
        // Avoid collapsing a 2D stroke into a line when the enclosing canvas is smaller than 2*padding + 1.
        if (oldRaw.width > 0.0001 && newRaw.width < 1) || (oldRaw.height > 0.0001 && newRaw.height < 1) {
            return nil
        }
        let map = { (candidate: CGPoint) in
            let mappedX = oldRaw.width > 0.0001
                ? newRaw.minX + (candidate.x - oldRaw.minX) / oldRaw.width * newRaw.width
                : newRaw.midX
            let mappedY = oldRaw.height > 0.0001
                ? newRaw.minY + (candidate.y - oldRaw.minY) / oldRaw.height * newRaw.height
                : newRaw.midY
            return CGPoint(x: mappedX, y: mappedY)
        }
        switch kind {
        case .freehand:
            return .freehand(points: points.map(map))
        case .highlighter:
            return .highlighter(points: points.map(map))
        default:
            return nil
        }
    }

    private static func pointStrokeGeometry(
        for kind: AnnotationKind,
        item: AnnotationItem
    ) -> ([CGPoint], CGFloat)? {
        switch kind {
        case let .freehand(rawPoints):
            (rawPoints, max(4, item.lineWidth / 2))
        case let .highlighter(rawPoints):
            (rawPoints, AnnotationEditing.highlighterWidth(for: item.lineWidth) / 2)
        default:
            nil
        }
    }
}
