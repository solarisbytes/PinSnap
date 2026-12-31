import AppKit

extension PinAnnotationCanvasView {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        updateCursor(atViewPoint: viewPoint)
        updateHoveredAnnotation(atViewPoint: viewPoint)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hoveredAnnotationID != nil {
            hoveredAnnotationID = nil
            needsDisplay = true
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(atViewPoint: convert(event.locationInWindow, from: nil))
    }

    private func updateCursor(atViewPoint viewPoint: CGPoint) {
        let logical = PinAnnotationGeometry.viewToLogical(
            viewPoint,
            viewSize: bounds.size,
            logicalSize: logicalSize
        )
        let kind = CanvasCursorResolver.resolve(CanvasCursorContext(
            activeTool: activeTool,
            point: logical,
            annotationPoint: logical,
            selection: logicalBounds,
            selectedAnnotation: selectedAnnotation,
            isOverToolbar: false,
            annotationHitTolerance: hitTolerance,
            annotationHandleHitRadius: handleHitRadius,
            drag: cursorDragState
        ))
        kind.nsCursor.set()
    }

    private var cursorDragState: CanvasCursorDragState {
        guard let dragMode else { return .none }
        switch dragMode {
        case .drawAnnotation:
            return .drawing
        case .eraseAnnotations:
            return .erasing
        case .moveAnnotation:
            return .movingAnnotation
        case let .resizeAnnotation(_, handle, _, _):
            return .resizingAnnotation(handle)
        }
    }

    private func updateHoveredAnnotation(atViewPoint viewPoint: CGPoint) {
        let logical = PinAnnotationGeometry.viewToLogical(
            viewPoint,
            viewSize: bounds.size,
            logicalSize: logicalSize
        )
        let next: UUID?
        if dragMode == nil, activeTextField == nil {
            let hitID = AnnotationEditing.hitTest(
                point: logical,
                in: history.annotations,
                tolerance: hitTolerance
            )
            next = hitID == selectedAnnotationID ? nil : hitID
        } else {
            next = nil
        }
        if next != hoveredAnnotationID {
            hoveredAnnotationID = next
            needsDisplay = true
        }
    }
}
