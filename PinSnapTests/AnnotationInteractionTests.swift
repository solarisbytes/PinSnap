import AppKit
import Carbon.HIToolbox
@testable import PinSnap
import Testing

@MainActor
struct AnnotationInteractionTests {
    private func makeView(width: Int = 300, height: Int = 300) throws -> SelectionView {
        let image = try ToolbarTestSupport.makeImage(width: width, height: height)
        let view = SelectionView(
            image: image,
            screenSize: CGSize(width: width, height: height),
            magnifierEnabled: false
        )
        view.selectionRect = CGRect(x: 0, y: 0, width: width, height: height)
        view.layoutToolbar()
        return view
    }

    @Test("Tapered arrow geometry uses a sleek capped WeChat-style head that scales down cleanly on short arrows")
    func taperedArrowGeometry() throws {
        let long = TaperedArrowGeometry.metrics(forLength: 300, lineWidth: 4)
        let longer = TaperedArrowGeometry.metrics(forLength: 500, lineWidth: 4)
        #expect(abs(long.headLength - 27.2) < 0.001)
        #expect(abs(long.headWidth - 20.672) < 0.001)
        #expect(abs(long.neckWidth - 7.85536) < 0.001)
        #expect(abs(long.tailWidth - 1.52) < 0.001)
        #expect(long == longer)
        #expect(long.tailWidth < long.neckWidth)
        #expect(long.neckWidth < long.headWidth)

        let short = TaperedArrowGeometry.metrics(forLength: 40, lineWidth: 4)
        #expect(abs(short.headLength - 19.2) < 0.001)
        #expect(short.headLength < long.headLength)

        let thick = TaperedArrowGeometry.metrics(forLength: 300, lineWidth: 7)
        #expect(thick.headLength > long.headLength)

        let shape = try #require(TaperedArrowGeometry.shape(
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: 300, y: 0),
            lineWidth: 4
        ))
        #expect(abs(shape.tailTop.y - 0.76) < 0.001)
        #expect(abs(shape.tailBottom.y + 0.76) < 0.001)
        #expect(abs(shape.barbTop.x - 272.8) < 0.001)
        #expect(abs(shape.barbTop.y - 10.336) < 0.001)
        #expect(abs(shape.neckTop.x - 277.696) < 0.001)
        #expect(shape.neckTop.y < shape.barbTop.y)
        #expect(shape.tip == CGPoint(x: 300, y: 0))

        // Downscaled rendering (< 1x) must scale head and tail proportionally instead of clamping unit to 1.
        let half = TaperedArrowGeometry.metrics(forLength: 150, lineWidth: 2, scale: 0.5)
        #expect(abs(half.headLength - long.headLength * 0.5) < 0.001)
        #expect(abs(half.headWidth - long.headWidth * 0.5) < 0.001)
        #expect(abs(half.neckWidth - long.neckWidth * 0.5) < 0.001)
        #expect(abs(half.tailWidth - long.tailWidth * 0.5) < 0.001)

        // Exact hit testing must include the rounded semicircular tail cap drawn by AnnotationVectorDrawer.
        #expect(TaperedArrowGeometry.contains(point: CGPoint(x: -0.5, y: 0), shape: shape, tolerance: 0))
        #expect(!TaperedArrowGeometry.contains(point: CGPoint(x: -1.0, y: 0), shape: shape, tolerance: 0))
    }

    @Test("Default opacity is 100% across preferences and annotation tool state")
    func defaultOpacityIsFull() throws {
        let suite = "PinSnapTests.OpacityDefaults.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let loaded = CapturePreferencesStore(defaults: defaults).load()
        #expect(CapturePreferences.default.opacity == 1.0)
        #expect(CapturePreferences.default.highlighterOpacity == 1.0)
        #expect(loaded.opacity == 1.0)
        #expect(loaded.highlighterOpacity == 1.0)
        let highlighterState = AnnotationToolState(tool: .highlighter)
        #expect(highlighterState.opacity == 1.0)
        #expect(highlighterState.highlighterOpacity == 1.0)
    }

    @Test("New installs default to tapered arrows while legacy arrow preferences stay intact")
    func arrowStylePreferenceMigration() throws {
        let suite = "PinSnapTests.ArrowPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CapturePreferencesStore(defaults: defaults)
        #expect(store.load().arrowStyle == .tapered)
        #expect(CapturePreferences.default.arrowStyle == .tapered)

        defaults.set("single", forKey: "annotation.defaultArrowStyle")
        #expect(store.load().arrowStyle == .single)
        defaults.set("double", forKey: "annotation.defaultArrowStyle")
        #expect(store.load().arrowStyle == .double)
        defaults.set("tapered", forKey: "annotation.defaultArrowStyle")
        #expect(store.load().arrowStyle == .tapered)
    }

    @Test("Cursor resolver maps canvas regions, drag states, and toolbar controls consistently")
    func cursorResolution() throws {
        let selection = CGRect(x: 0, y: 0, width: 200, height: 200)
        let rectItem = AnnotationItem(kind: .rectangle(rect: CGRect(x: 50, y: 50, width: 60, height: 40)))
        let handlePoint = try #require(AnnotationEditing.handles(for: rectItem).first?.point)

        func resolve(
            tool: AnnotationTool,
            point: CGPoint,
            annotationPoint: CGPoint? = nil,
            selected: AnnotationItem? = nil,
            overToolbar: Bool = false,
            drag: CanvasCursorDragState = .none
        ) -> CanvasCursorKind {
            CanvasCursorResolver.resolve(CanvasCursorContext(
                activeTool: tool,
                point: point,
                annotationPoint: annotationPoint ?? point,
                selection: selection,
                selectedAnnotation: selected,
                isOverToolbar: overToolbar,
                annotationHitTolerance: 6,
                annotationHandleHitRadius: 7,
                drag: drag
            ))
        }

        #expect(resolve(tool: .rectangle, point: CGPoint(x: 150, y: 150)) == .crosshair)
        #expect(resolve(tool: .text, point: CGPoint(x: 150, y: 150)) == .iBeam)
        #expect(resolve(tool: .select, point: CGPoint(x: 150, y: 150)) == .openHand)
        #expect(resolve(tool: .rectangle, point: CGPoint(x: 70, y: 70), selected: rectItem) == .openHand)
        #expect(resolve(tool: .rectangle, point: handlePoint, selected: rectItem) == .resize(.topLeft))
        #expect(resolve(tool: .select, point: CGPoint(x: 150, y: 150), overToolbar: true) == .arrow)
        #expect(resolve(tool: .rectangle, point: CGPoint(x: 150, y: 150), drag: .movingAnnotation) == .closedHand)
        #expect(resolve(tool: .rectangle, point: CGPoint(x: 150, y: 150), drag: .drawing) == .crosshair)
        #expect(resolve(tool: .arrow, point: CGPoint(x: 150, y: 150), drag: .resizingAnnotation(.arrowEnd)) ==
            .crosshair)
        #expect(resolve(tool: .arrow, point: CGPoint(x: 150, y: 150), drag: .resizingAnnotation(.rectHandle(.right))) ==
            .resize(.right))

        #expect(ToolbarCursorPolicy.cursor(isEnabled: true) == .pointingHand)
        #expect(ToolbarCursorPolicy.cursor(isEnabled: false) == .arrow)
        #expect(ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false) == .arrow)
    }

    @Test("Arrow style segment exposes three states and hides line style for tapered arrows")
    func arrowStyleToolbarState() {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.selectedTool = .arrow
        toolbar.presentSubToolbar(.tool(.arrow), toggle: false)
        #expect(!toolbar.arrowStyleSegment.isHidden)
        #expect(toolbar.arrowStyleSegment.segmentCount == 3)
        #expect(toolbar.selectedArrowStyle == .tapered)
        #expect(toolbar.lineStyleSegment.isHidden)

        toolbar.arrowStyleSegment.selectedSegment = 0
        toolbar.arrowStyleChanged(toolbar.arrowStyleSegment)
        #expect(toolbar.selectedArrowStyle == .single)
        #expect(!toolbar.lineStyleSegment.isHidden)

        toolbar.arrowStyleSegment.selectedSegment = 2
        toolbar.arrowStyleChanged(toolbar.arrowStyleSegment)
        #expect(toolbar.selectedArrowStyle == .double)
        #expect(!toolbar.lineStyleSegment.isHidden)

        toolbar.arrowStyleSegment.selectedSegment = 1
        toolbar.arrowStyleChanged(toolbar.arrowStyleSegment)
        #expect(toolbar.selectedArrowStyle == .tapered)
        #expect(toolbar.lineStyleSegment.isHidden)
    }

    @Test("Click selects an existing shape while dragging draws a new one; selected shapes move directly")
    func directEditingWhileDrawToolActive() throws {
        let view = try makeView()
        defer { view.cleanup() }
        view.activeTool = .rectangle
        view.toolbarView.selectedTool = .rectangle
        let existing = AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 40, y: 40, width: 80, height: 60)),
            color: .blue
        )
        view.history.append(existing)

        // Single click on an unselected shape selects it without creating a new annotation.
        view.handleExternalMouseDown(atPrimaryLocal: CGPoint(x: 60, y: 60), clickCount: 1, isShiftPressed: false)
        view.handleExternalMouseUp(atPrimaryLocal: CGPoint(x: 60, y: 60))
        #expect(view.selectedAnnotationID == existing.id)
        #expect(view.annotations.count == 1)

        // Dragging the selected body moves it, even while the rectangle tool remains active.
        view.handleExternalMouseDown(atPrimaryLocal: CGPoint(x: 60, y: 60), clickCount: 1, isShiftPressed: false)
        view.handleExternalDrag(toPrimaryLocal: CGPoint(x: 80, y: 70), isShiftPressed: false)
        view.handleExternalMouseUp(atPrimaryLocal: CGPoint(x: 80, y: 70))
        #expect(view.annotations.count == 1)
        let moved = try #require(view.annotations.first)
        if case let .rectangle(rect) = moved.kind {
            #expect(abs(rect.minX - 60) < 0.001)
            #expect(abs(rect.minY - 50) < 0.001)
        } else {
            Issue.record("Expected rectangle")
        }

        // Dragging from empty canvas draws a new shape and auto-selects it.
        view.handleExternalMouseDown(atPrimaryLocal: CGPoint(x: 180, y: 180), clickCount: 1, isShiftPressed: false)
        view.handleExternalDrag(toPrimaryLocal: CGPoint(x: 240, y: 230), isShiftPressed: false)
        view.handleExternalMouseUp(atPrimaryLocal: CGPoint(x: 240, y: 230))
        #expect(view.annotations.count == 2)
        #expect(view.selectedAnnotationID == view.annotations.last?.id)
        #expect(view.selectedAnnotationID != existing.id)
    }

    @Test("Esc deselects the selected annotation before cancelling the capture")
    func escapeDeselectsBeforeCancelling() throws {
        let view = try makeView()
        defer { view.cleanup() }
        view.activeTool = .select
        view.toolbarView.selectedTool = .select
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 50, y: 50, width: 60, height: 40)))
        view.history.append(item)
        view.selectedAnnotationID = item.id
        #expect(view.toolbarView.presentedSubToolbar == .tool(.rectangle))

        view.handleEscapeKey()
        #expect(view.selectedAnnotationID == nil)
        #expect(view.toolbarView.presentedSubToolbar == nil)
        var cancelled = 0
        view.onCancel = { cancelled += 1 }
        view.handleEscapeKey()
        #expect(cancelled == 1)
    }

    @Test("Arrow keys nudge the selected annotation by pixel steps and Shift uses 10px")
    func arrowKeysNudgeSelectedAnnotation() throws {
        let view = try makeView()
        defer { view.cleanup() }
        view.activeTool = .select
        view.toolbarView.selectedTool = .select
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 50, y: 50, width: 60, height: 40)))
        view.history.append(item)
        view.selectedAnnotationID = item.id

        try view.keyDown(with: keyEvent(keyCode: kVK_LeftArrow, flags: []))
        if case let .rectangle(rect) = try #require(view.selectedAnnotation).kind {
            #expect(abs(rect.minX - 49) < 0.001)
        } else {
            Issue.record("Expected rectangle after nudge")
        }

        try view.keyDown(with: keyEvent(keyCode: kVK_RightArrow, flags: [.shift]))
        if case let .rectangle(rect) = try #require(view.selectedAnnotation).kind {
            #expect(abs(rect.minX - 59) < 0.001)
        } else {
            Issue.record("Expected rectangle after shift nudge")
        }
    }

    @Test("Delete removes the selected annotation")
    func deleteKeyRemovesSelectedAnnotation() throws {
        let view = try makeView()
        defer { view.cleanup() }
        view.activeTool = .select
        view.toolbarView.selectedTool = .select
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 50, y: 50, width: 60, height: 40)))
        view.history.append(item)
        view.selectedAnnotationID = item.id
        try view.keyDown(with: keyEvent(keyCode: kVK_Delete, flags: []))
        #expect(view.annotations.isEmpty)
        #expect(view.selectedAnnotationID == nil)
    }

    private func keyEvent(keyCode: Int, flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: UInt16(keyCode)
        ))
    }

    @Test("Freehand and highlighter expose corner handles and scale their points; reset applies to selection")
    func freehandHandlesAndResetSelection() throws {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let freehand = AnnotationItem(kind: .freehand(points: [
            CGPoint(x: 20, y: 20),
            CGPoint(x: 100, y: 20),
            CGPoint(x: 100, y: 80)
        ]))
        let handles = AnnotationEditing.handles(for: freehand)
        #expect(handles.count == 4)
        let resized = AnnotationEditing.resized(
            freehand,
            handle: .rectHandle(.topRight),
            to: CGPoint(x: 160, y: 120),
            in: bounds
        )
        if case let .freehand(points) = resized.kind {
            #expect(points.count == 3)
            #expect(points[2].x > 100)
            #expect(points[2].y > 80)
        } else {
            Issue.record("Expected freehand")
        }

        let view = try makeView()
        defer { view.cleanup() }
        let item = AnnotationItem(
            kind: .arrow(start: CGPoint(x: 20, y: 20), end: CGPoint(x: 120, y: 80)),
            color: .blue,
            lineWidth: 7,
            arrowStyle: .single
        )
        view.history.append(item)
        view.selectedAnnotationID = item.id
        view.toolbarView.onResetStyles?()
        let reset = try #require(view.selectedAnnotation)
        #expect(reset.color == .red)
        #expect(reset.lineWidth == 4)
        #expect(reset.arrowStyle == .tapered)
        #expect(view.toolbarView.selectedArrowStyle == .tapered)
        #expect(view.toolbarView.lineStyleSegment.isHidden)
    }
}
