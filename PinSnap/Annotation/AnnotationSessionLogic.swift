import CoreGraphics
import Foundation

enum AnnotationSelectHitAction {
    case resize(id: UUID, handle: AnnotationControlHandle, original: AnnotationItem)
    case editText(AnnotationItem)
    case move(id: UUID, original: AnnotationItem)
    case none
}

/// Pure hit-test and incremental update rules shared by selection-capture and pin re-annotation canvases.
enum AnnotationSessionLogic {
    static func selectAction(
        at point: CGPoint,
        clickCount: Int,
        selected: AnnotationItem?,
        items: [AnnotationItem],
        tolerance: CGFloat = 6,
        handleHitRadius: CGFloat = 7
    ) -> AnnotationSelectHitAction {
        if let selected, let handle = AnnotationEditing.hitTestHandle(
            at: point,
            for: selected,
            hitRadius: handleHitRadius
        ) {
            return .resize(id: selected.id, handle: handle, original: selected)
        }
        guard let hitID = AnnotationEditing.hitTest(point: point, in: items, tolerance: tolerance),
              let hitItem = items.first(where: { $0.id == hitID })
        else {
            return .none
        }
        if clickCount >= 2, case .text = hitItem.kind {
            return .editText(hitItem)
        }
        return .move(id: hitID, original: hitItem)
    }

    static func eraseAlongSegment(
        from start: CGPoint,
        to end: CGPoint,
        history: inout AnnotationHistory,
        step: CGFloat = 4
    ) {
        let distance = hypot(end.x - start.x, end.y - start.y)
        let steps = max(1, Int(ceil(distance / max(step, 1))))
        for index in 0 ... steps {
            let ratio = CGFloat(index) / CGFloat(steps)
            let sample = CGPoint(
                x: start.x + (end.x - start.x) * ratio,
                y: start.y + (end.y - start.y) * ratio
            )
            if let hitID = AnnotationEditing.hitTest(point: sample, in: history.annotations) {
                history.previewRemove(id: hitID)
            }
        }
    }

    static func drawPoints(
        tool: AnnotationTool,
        existing: [CGPoint],
        next point: CGPoint
    ) -> [CGPoint] {
        guard tool == .freehand || tool == .highlighter else { return existing }
        var updated = existing
        updated.append(point)
        return updated
    }

    static func opacityDelta(scrollingDeltaY: CGFloat, hasPreciseDeltas: Bool) -> CGFloat {
        scrollingDeltaY * (hasPreciseDeltas ? 0.008 : 0.05)
    }
}
