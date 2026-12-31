import AppKit
@testable import PinSnap
import Testing

@MainActor
struct AnnotationInteractionRegressionTests {
    private func makeView() throws -> SelectionView {
        let image = try ToolbarTestSupport.makeImage(width: 300, height: 300)
        let view = SelectionView(
            image: image,
            screenSize: CGSize(width: 300, height: 300),
            magnifierEnabled: false
        )
        view.selectionRect = CGRect(x: 0, y: 0, width: 300, height: 300)
        view.layoutToolbar()
        return view
    }

    @Test("Tapered arrow hit testing and selection bounds include the capped arrowhead")
    func taperedArrowHitTestAndBounds() {
        let arrow = AnnotationItem(
            kind: .arrow(start: CGPoint(x: 20, y: 50), end: CGPoint(x: 320, y: 50)),
            lineWidth: 4,
            arrowStyle: .tapered
        )
        // Head base is at x=292.8 with half-width ~10.34; this point lies near the barb inside the filled head.
        let headPoint = CGPoint(x: 294, y: 58)
        #expect(AnnotationEditing.hitTest(point: headPoint, in: [arrow], tolerance: 2) == arrow.id)
        let bounds = AnnotationEditing.boundingRect(for: arrow)
        #expect(bounds.contains(headPoint))
        #expect(bounds.height > 20)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 294, y: 120), in: [arrow]) == nil)
    }

    @Test("Freehand resize maps points to the dragged bounds without padding drift")
    func freehandResizeDoesNotDrift() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let freehand = AnnotationItem(kind: .freehand(points: [
            CGPoint(x: 20, y: 20),
            CGPoint(x: 100, y: 20),
            CGPoint(x: 100, y: 80)
        ]))
        let resized = AnnotationEditing.resized(
            freehand,
            handle: .rectHandle(.topRight),
            to: CGPoint(x: 200, y: 140),
            in: bounds
        )
        let resizedBounds = AnnotationEditing.boundingRect(for: resized)
        #expect(abs(resizedBounds.maxX - 200) < 0.01)
        #expect(abs(resizedBounds.maxY - 140) < 0.01)
        if case let .freehand(points) = resized.kind {
            #expect(abs(points[0].x - 20) < 0.01)
            #expect(abs(points[0].y - 20) < 0.01)
        } else {
            Issue.record("Expected freehand")
        }
    }

    @Test("Active tool click closes the style sub-toolbar instead of reopening it after selection clears")
    func activeToolClickDoesNotReopenClosedSubToolbar() throws {
        let view = try makeView()
        defer { view.cleanup() }
        view.activeTool = .rectangle
        view.toolbarView.selectedTool = .rectangle
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 40, y: 40, width: 80, height: 60)))
        view.history.append(item)
        view.selectedAnnotationID = item.id
        #expect(view.toolbarView.presentedSubToolbar == .tool(.rectangle))

        let rectangleButton = try #require(view.toolbarView.directToolButtons[.rectangle])
        view.toolbarView.toolButtonClicked(rectangleButton)
        #expect(view.selectedAnnotationID == nil)
        #expect(view.toolbarView.presentedSubToolbar == nil)
    }

    @Test("Eraser cursor stays crosshair over the selected annotation instead of showing direct-edit cursors")
    func eraserCursorIgnoresSelectedAnnotationHandles() {
        let selection = CGRect(x: 0, y: 0, width: 200, height: 200)
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 50, y: 50, width: 60, height: 40)))
        let handlePoint = AnnotationEditing.handles(for: item).first?.point ?? CGPoint(x: 50, y: 90)
        let context = CanvasCursorContext(
            activeTool: .eraser,
            point: handlePoint,
            annotationPoint: handlePoint,
            selection: selection,
            selectedAnnotation: item,
            isOverToolbar: false,
            annotationHitTolerance: 6,
            annotationHandleHitRadius: 7,
            drag: .none
        )
        #expect(CanvasCursorResolver.resolve(context) == .crosshair)
        let bodyPoint = CGPoint(x: 70, y: 70)
        let bodyContext = CanvasCursorContext(
            activeTool: .eraser,
            point: bodyPoint,
            annotationPoint: bodyPoint,
            selection: selection,
            selectedAnnotation: item,
            isOverToolbar: false,
            annotationHitTolerance: 6,
            annotationHandleHitRadius: 7,
            drag: .none
        )
        #expect(CanvasCursorResolver.resolve(bodyContext) == .crosshair)
    }

    @Test("Opening the extras group with a selected rectangle shows extras style options, not rectangle fill options")
    func extrasGroupStyleOptionsFollowPresentedGroup() throws {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.selectedTool = .select
        toolbar.inspectedAnnotationTool = .rectangle
        toolbar.isShapeFilled = false
        let extrasButton = try #require(toolbar.groupToolButtons[.extras])
        toolbar.groupButtonClicked(extrasButton)
        #expect(toolbar.presentedSubToolbar == .group(.extras))
        #expect(toolbar.fillModeSegment.isHidden)
    }

    @Test("Pin canvas latches drag threshold across round-trip strokes")
    func pinDragLatchCreatesRoundTripStroke() throws {
        let image = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let toolbar = ToolbarView(frame: .zero, mode: .pinAnnotation)
        let canvas = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: CGSize(width: 200, height: 200),
            toolbarView: toolbar
        )
        defer { canvas.cleanup() }
        canvas.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        canvas.activeTool = .freehand
        toolbar.selectedTool = .freehand
        let start = CGPoint(x: 60, y: 60)
        canvas.mouseDownViewPoint = start
        canvas.handleMouseDown(at: start, clickCount: 1, isShiftPressed: false)
        // Simulate a drag that moved far away (latching didDragSinceMouseDown) and ended near start.
        canvas.didDragSinceMouseDown = true
        canvas.dragMode = .drawAnnotation(
            tool: .freehand,
            start: start,
            current: CGPoint(x: 61, y: 61),
            points: [start, CGPoint(x: 100, y: 100), CGPoint(x: 61, y: 61)],
            isShiftPressed: false
        )
        let upEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: start,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ))
        canvas.mouseUp(with: upEvent)
        #expect(canvas.annotations.count == 1)
        #expect(canvas.selectedAnnotationID == canvas.annotations.first?.id)
    }

    @Test("Pin canvas supports tiered right-click exit")
    func pinRightClickUsesTieredExit() throws {
        let image = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let toolbar = ToolbarView(frame: .zero, mode: .pinAnnotation)
        let canvas = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: CGSize(width: 200, height: 200),
            toolbarView: toolbar
        )
        defer { canvas.cleanup() }
        canvas.activeTool = .freehand
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 40, y: 40, width: 60, height: 40)))
        canvas.history.append(item)
        canvas.selectedAnnotationID = item.id
        var cancelled = 0
        canvas.onCancel = { cancelled += 1 }
        let rightEvent = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ))
        canvas.rightMouseDown(with: rightEvent)
        #expect(canvas.selectedAnnotationID == nil)
        #expect(cancelled == 0)
        toolbar.presentSubToolbar(.tool(.freehand), toggle: false)
        canvas.rightMouseDown(with: rightEvent)
        #expect(toolbar.presentedSubToolbar == nil)
        #expect(cancelled == 0)
        canvas.rightMouseDown(with: rightEvent)
        #expect(cancelled == 1)
    }

    @Test("Short thick tapered arrows keep tail <= neck and freehand resize avoids collapsing 2D strokes")
    func geometryInvariantsAtMinimumSize() {
        let shortThick = TaperedArrowGeometry.metrics(forLength: 10, lineWidth: 7)
        #expect(shortThick.tailWidth <= shortThick.neckWidth)

        let bounds = CGRect(x: 0, y: 0, width: 300, height: 300)
        let freehand = AnnotationItem(
            kind: .freehand(points: [
                CGPoint(x: 20, y: 20),
                CGPoint(x: 100, y: 20),
                CGPoint(x: 100, y: 80)
            ]),
            lineWidth: 4
        )
        let collapsed = AnnotationEditing.resized(
            freehand,
            handle: .rectHandle(.topRight),
            to: CGPoint(x: 20, y: 20),
            in: bounds
        )
        if case let .freehand(points) = collapsed.kind {
            let raw = AnnotationEditing.pointsBounds(points, pad: 0)
            #expect(raw.width >= 0.99)
            #expect(raw.height >= 0.99)
        } else {
            Issue.record("Expected freehand")
        }

        // Enclosing bounds narrower than 2*padding + 1 must not flatten a 2D highlighter stroke.
        let narrowBounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        let highlighter = AnnotationItem(
            kind: .highlighter(points: [
                CGPoint(x: 4, y: 4),
                CGPoint(x: 16, y: 4),
                CGPoint(x: 16, y: 16)
            ]),
            lineWidth: 7
        )
        let preserved = AnnotationEditing.resized(
            highlighter,
            handle: .rectHandle(.topRight),
            to: CGPoint(x: 20, y: 20),
            in: narrowBounds
        )
        #expect(preserved.kind == highlighter.kind)
    }

    @Test("Draw tool accepts clicks inside zoomed selection even when mapped source point falls outside display rect")
    func zoomedDrawToolAcceptsDisplaySelectionClick() throws {
        let image = try ToolbarTestSupport.makeImage(width: 400, height: 400)
        let view = SelectionView(
            image: image,
            screenSize: CGSize(width: 400, height: 400),
            magnifierEnabled: false
        )
        defer { view.cleanup() }
        // Display selection sits in [150, 250], while contentSourceRect maps display points to [0, 50]
        // (outside the display selection rect).
        view.selectionRect = CGRect(x: 150, y: 150, width: 100, height: 100)
        view.contentSourceRect = CGRect(x: 0, y: 0, width: 50, height: 50)
        view.activeTool = .rectangle
        view.toolbarView.selectedTool = .rectangle

        view.handleMouseDown(at: CGPoint(x: 200, y: 200), clickCount: 1, isShiftPressed: false)
        if case .drawAnnotation = view.dragMode {
            // Expected: starts drawing in source space instead of falling through to selection rect move/resize.
        } else {
            Issue.record("Expected drawAnnotation drag mode, got \(String(describing: view.dragMode))")
        }
    }
}
