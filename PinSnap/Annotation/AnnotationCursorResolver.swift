import AppKit

enum CanvasCursorKind: Equatable, Sendable {
    case arrow
    case crosshair
    case iBeam
    case pointingHand
    case openHand
    case closedHand
    case resize(SelectionHandle)

    @MainActor
    var nsCursor: NSCursor {
        switch self {
        case .arrow: .arrow
        case .crosshair: .crosshair
        case .iBeam: .iBeam
        case .pointingHand: .pointingHand
        case .openHand: .openHand
        case .closedHand: .closedHand
        case let .resize(handle): OverlayDrawing.resizeCursor(for: handle)
        }
    }
}

enum CanvasCursorDragState: Equatable, Sendable {
    case none
    case movingSelection
    case movingAnnotation
    case resizingSelection(SelectionHandle)
    case resizingAnnotation(AnnotationControlHandle)
    case drawing
    case newSelection
    case erasing
}

struct CanvasCursorContext: Sendable {
    let activeTool: AnnotationTool
    let point: CGPoint
    let annotationPoint: CGPoint
    let selection: CGRect?
    let selectedAnnotation: AnnotationItem?
    let isOverToolbar: Bool
    let annotationHitTolerance: CGFloat
    let annotationHandleHitRadius: CGFloat
    let drag: CanvasCursorDragState
}

/// Pure cursor resolution shared by the capture overlay and pin annotation canvas. Keeping the decision logic free of
/// view state makes every tool/cursor combination unit-testable.
enum CanvasCursorResolver {
    static func resolve(_ context: CanvasCursorContext) -> CanvasCursorKind {
        if let dragCursor = dragCursor(for: context.drag) {
            return dragCursor
        }
        if context.isOverToolbar { return .arrow }
        guard let selection = context.selection else {
            return defaultCursor(for: context.activeTool)
        }
        let selectedCursor = context.activeTool == .eraser ? nil : selectedAnnotationCursor(for: context)
        if let selectedCursor { return selectedCursor }
        return canvasCursor(for: context, selection: selection)
    }

    private static func dragCursor(for drag: CanvasCursorDragState) -> CanvasCursorKind? {
        switch drag {
        case .movingSelection, .movingAnnotation:
            .closedHand
        case let .resizingSelection(handle):
            .resize(handle)
        case let .resizingAnnotation(handle):
            cursor(for: handle)
        case .drawing, .newSelection, .erasing:
            .crosshair
        case .none:
            nil
        }
    }

    private static func defaultCursor(for tool: AnnotationTool) -> CanvasCursorKind {
        tool == .text ? .iBeam : .crosshair
    }

    private static func selectedAnnotationCursor(for context: CanvasCursorContext) -> CanvasCursorKind? {
        guard let selected = context.selectedAnnotation else { return nil }
        if let handle = AnnotationEditing.hitTestHandle(
            at: context.annotationPoint,
            for: selected,
            hitRadius: context.annotationHandleHitRadius
        ) {
            return cursor(for: handle)
        }
        let hit = AnnotationEditing.hitTest(
            point: context.annotationPoint,
            in: [selected],
            tolerance: context.annotationHitTolerance
        )
        return hit == nil ? nil : .openHand
    }

    private static func canvasCursor(
        for context: CanvasCursorContext,
        selection: CGRect
    ) -> CanvasCursorKind {
        if context.activeTool == .select {
            if let handle = SelectionGeometry.hitTestHandle(at: context.point, in: selection) {
                return .resize(handle)
            }
            return selection.contains(context.point) ? .openHand : .arrow
        }
        if context.activeTool == .text { return .iBeam }
        return selection.contains(context.point) ? .crosshair : defaultCursor(for: context.activeTool)
    }

    private static func cursor(for handle: AnnotationControlHandle) -> CanvasCursorKind {
        switch handle {
        case let .rectHandle(rectHandle):
            .resize(rectHandle)
        case .lineStart, .lineEnd, .arrowStart, .arrowEnd:
            .crosshair
        case .magnifierSource:
            .closedHand
        }
    }
}

enum ToolbarCursorPolicy {
    static func cursor(isEnabled: Bool, isClickableControl: Bool = true) -> CanvasCursorKind {
        isEnabled && isClickableControl ? .pointingHand : .arrow
    }
}
