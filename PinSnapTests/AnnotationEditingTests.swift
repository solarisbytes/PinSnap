import AppKit
import CoreGraphics
@testable import PinSnap
import Testing

struct AnnotationEditingTests {
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    @Test("hitTest hits annotations in topmost-first order")
    func hitTestTopmostFirst() {
        let bottom = AnnotationItem(kind: .rectangle(rect: CGRect(x: 20, y: 20, width: 200, height: 150)))
        let top = AnnotationItem(kind: .stepCounter(center: CGPoint(x: 80, y: 80), number: 1, radius: 14))
        let annotations = [bottom, top]

        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 80, y: 80), in: annotations) == top.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 180, y: 120), in: annotations) == bottom.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 350, y: 250), in: annotations) == nil)
    }

    @Test("hitTest accurately hits arrow segments and freehand strokes")
    func hitTestArrowAndFreehand() {
        let arrow = AnnotationItem(kind: .arrow(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 10)))
        let line = AnnotationItem(kind: .freehand(points: [CGPoint(x: 20, y: 60), CGPoint(x: 120, y: 60)]))
        let annotations = [arrow, line]

        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 60, y: 12), in: annotations) == arrow.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 60, y: 62), in: annotations) == line.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 60, y: 35), in: annotations) == nil)
    }

    @Test("moved clamps annotations within screenshot bounds")
    func movedClampsToBounds() {
        let rectItem = AnnotationItem(kind: .rectangle(rect: CGRect(x: 300, y: 200, width: 80, height: 60)))
        let moved = AnnotationEditing.moved(rectItem, by: CGPoint(x: 100, y: 100), in: bounds)
        if case let .rectangle(rect) = moved.kind {
            #expect(rect.maxX <= bounds.maxX)
            #expect(rect.maxY <= bounds.maxY)
        } else {
            Issue.record("Expected rectangle kind")
        }

        let step = AnnotationItem(kind: .stepCounter(center: CGPoint(x: 20, y: 20), number: 3, radius: 14))
        let movedStep = AnnotationEditing.moved(step, by: CGPoint(x: -50, y: -50), in: bounds)
        if case let .stepCounter(center, number, radius) = movedStep.kind {
            #expect(center == .zero)
            #expect(number == 3)
            #expect(radius == 14)
        } else {
            Issue.record("Expected stepCounter kind")
        }
    }

    @Test("resized supports rectangle and arrow handle adjustments and preserves ID on style updates")
    func resizedAndStyleUpdate() {
        let arrow = AnnotationItem(kind: .arrow(start: CGPoint(x: 10, y: 20), end: CGPoint(x: 80, y: 90)))
        let handle = AnnotationEditing.hitTestHandle(at: CGPoint(x: 80, y: 90), for: arrow)
        #expect(handle == .arrowEnd)

        let resizedArrow = AnnotationEditing.resized(
            arrow,
            handle: .arrowEnd,
            to: CGPoint(x: 150, y: 120),
            in: bounds
        )
        #expect(resizedArrow.id == arrow.id)
        if case let .arrow(start, end) = resizedArrow.kind {
            #expect(start == CGPoint(x: 10, y: 20))
            #expect(end == CGPoint(x: 150, y: 120))
        } else {
            Issue.record("Expected arrow kind")
        }

        let textItem = AnnotationItem(kind: .text(origin: CGPoint(x: 10, y: 10), content: "Old", fontSize: 14))
        let restyled = AnnotationEditing.updatedStyle(textItem, color: .blue, fontSize: 26)
        #expect(restyled.color == .blue)
        if case let .text(_, content, fontSize) = restyled.kind {
            #expect(content == "Old")
            #expect(fontSize == 26)
        } else {
            Issue.record("Expected text kind")
        }
    }

    @Test("arrow and freehand annotations keep their overall shape when moved against edges")
    func movedArrowAndFreehandPreserveShapeAtEdge() {
        let arrow = AnnotationItem(kind: .arrow(start: CGPoint(x: 300, y: 100), end: CGPoint(x: 380, y: 100)))
        let movedArrow = AnnotationEditing.moved(arrow, by: CGPoint(x: 100, y: 0), in: bounds)
        if case let .arrow(start, end) = movedArrow.kind {
            #expect(end.x == bounds.maxX)
            #expect(end.x - start.x == 80)
        } else {
            Issue.record("Expected arrow kind")
        }

        let freehand = AnnotationItem(kind: .freehand(points: [
            CGPoint(x: 320, y: 50),
            CGPoint(x: 350, y: 80),
            CGPoint(x: 380, y: 50)
        ]))
        let movedFreehand = AnnotationEditing.moved(freehand, by: CGPoint(x: 100, y: 0), in: bounds)
        if case let .freehand(points) = movedFreehand.kind {
            #expect(points.count == 3)
            #expect(points[2].x == bounds.maxX)
            #expect(points[2].x - points[0].x == 60)
        } else {
            Issue.record("Expected freehand kind")
        }
    }

    @Test("CJK text annotation boundingRect uses real font metrics and hits characters on the right")
    func cjkTextBoundingAndHitTest() {
        let cjkText = "\u{8FD9}\u{662F}\u{4E00}\u{6BB5}\u{4E2D}\u{6587}\u{6D4B}\u{8BD5}\u{6587}\u{672C}"
        let item = AnnotationItem(kind: .text(origin: CGPoint(x: 20, y: 100), content: cjkText, fontSize: 26))
        let rect = AnnotationEditing.boundingRect(for: item)
        #expect(rect.width > 240)
        let rightSidePoint = CGPoint(x: rect.maxX - 10, y: rect.midY)
        #expect(AnnotationEditing.hitTest(point: rightSidePoint, in: [item]) == item.id)
    }

    @MainActor
    @Test("ToolbarView keeps main height fixed and presents a sub-toolbar when select targets an annotation")
    func toolbarShowsOptionsForSelectedAnnotation() {
        let toolbar = ToolbarView(frame: CGRect(x: 0, y: 0, width: 420, height: 60))
        toolbar.selectedTool = .select
        toolbar.inspectedAnnotationTool = nil
        #expect(toolbar.fittingSize.height < 50)
        #expect(toolbar.presentedSubToolbar == nil)

        toolbar.inspectedAnnotationTool = .rectangle
        toolbar.selectedColor = .blue
        toolbar.selectedLineWidth = 7
        toolbar.presentInspectedAnnotationSubToolbarIfNeeded()
        toolbar.layoutSubtreeIfNeeded()
        #expect(toolbar.fittingSize.height < 50)
        #expect(toolbar.presentedSubToolbar == .tool(.rectangle))
        #expect(!toolbar.optionsContainer.isHidden)

        toolbar.inspectedAnnotationTool = nil
        toolbar.layoutSubtreeIfNeeded()
        #expect(toolbar.fittingSize.height < 50)
        #expect(toolbar.presentedSubToolbar == nil)
        #expect(toolbar.optionsContainer.isHidden)
    }

    @Test(
        "Rounded rectangle and magnifier support hit testing, move clamping, source drag, and style retention"
    )
    func roundedRectAndMagnifierEditing() {
        let rounded = AnnotationItem(
            kind: .roundedRectangle(rect: CGRect(x: 40, y: 40, width: 100, height: 60), cornerRadius: 10),
            color: .blue,
            lineWidth: 4,
            opacity: 0.6,
            lineStyle: .dashed
        )
        let movedRounded = AnnotationEditing.moved(rounded, by: CGPoint(x: 20, y: 10), in: bounds)
        #expect(movedRounded.opacity == 0.6)
        #expect(movedRounded.lineStyle == .dashed)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 80, y: 70), in: [movedRounded]) == movedRounded.id)

        let mag = AnnotationItem(
            kind: .magnifier(
                sourceRect: CGRect(x: 20, y: 20, width: 40, height: 40),
                targetRect: CGRect(x: 120, y: 20, width: 80, height: 80),
                magnification: 2.0,
                shape: .circle,
                showBorder: true,
                showConnector: true
            ),
            color: .red
        )
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 160, y: 60), in: [mag]) == mag.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 40, y: 40), in: [mag]) == mag.id)
        #expect(
            AnnotationEditing.hitTestHandle(at: CGPoint(x: 40, y: 40), for: mag) == .magnifierSource
        )
        let draggedSource = AnnotationEditing.resized(
            mag,
            handle: .magnifierSource,
            to: CGPoint(x: 60, y: 80),
            in: bounds
        )
        if case let .magnifier(newSource, newTarget, _, _, _, _) = draggedSource.kind {
            #expect(abs(newSource.midX - 60) < 0.001)
            #expect(abs(newSource.midY - 80) < 0.001)
            #expect(newTarget == CGRect(x: 120, y: 20, width: 80, height: 80))
        } else {
            Issue.record("Expected magnifier kind")
        }

        let updatedMag = AnnotationEditing.updatedMagnifier(mag, magnification: 4.0, shape: .square, in: bounds)
        if case let .magnifier(src, _, factor, shape, _, _) = updatedMag.kind {
            #expect(factor == 4.0)
            #expect(shape == .square)
            #expect(abs(src.width - 20) < 0.001)
        } else {
            Issue.record("Expected magnifier kind")
        }
    }

    @Test("text annotation background extends boundingRect and toggling stroke preserves background")
    @MainActor
    func textPillBoundsAndStyleToggle() throws {
        let plainText = AnnotationItem(kind: .text(origin: CGPoint(x: 40, y: 40), content: "Hi", fontSize: 18))
        let pillText = AnnotationItem(
            kind: .text(origin: CGPoint(x: 40, y: 40), content: "Hi", fontSize: 18),
            textStyle: AnnotationTextStyle(backgroundColor: .black)
        )
        let plainBounds = AnnotationEditing.boundingRect(for: plainText)
        let pillBounds = AnnotationEditing.boundingRect(for: pillText)
        #expect(pillBounds.width == plainBounds.width + 10)
        #expect(pillBounds.height == plainBounds.height + 5)

        let img = try #require(makeTinyTestImage())
        let view = SelectionView(image: img, screenSize: CGSize(width: 200, height: 200))
        let whitePillText = AnnotationItem(
            kind: .text(origin: CGPoint(x: 10, y: 10), content: "A", fontSize: 16),
            color: .white,
            textStyle: AnnotationTextStyle(backgroundColor: .black)
        )
        view.history.append(whitePillText)
        view.selectedAnnotationID = whitePillText.id
        view.toolbarView.isTextStrokeEnabled = true
        view.toolbarView.onToggleTextStroke?()
        let updatedText = try #require(view.selectedAnnotation)
        #expect(updatedText.textStyle.backgroundColor != nil)
        #expect(updatedText.textStyle.strokeWidth > 0)
    }

    @Test("cleanup only detaches its own NSColorPanel and opacity changes undo in one step")
    @MainActor
    func colorPanelDetachAndOpacityUndo() throws {
        let plainText = AnnotationItem(kind: .text(origin: CGPoint(x: 40, y: 40), content: "Hi", fontSize: 18))
        let img = try #require(makeTinyTestImage())
        let view = SelectionView(image: img, screenSize: CGSize(width: 200, height: 200))
        view.history.append(plainText)
        view.opacityScrollBaseline = view.history.annotations
        view.history.previewReplace(id: plainText.id, with: AnnotationEditing.updatedStyle(plainText, opacity: 0.4))
        view.commitPendingOpacityChangeIfNeeded()
        #expect(view.history.undoCount == 2)
        #expect(view.history.annotations.first?.opacity == 0.4)
        let didUndo = view.history.undo()
        #expect(didUndo)
        #expect(view.history.annotations.first?.opacity == 1.0)

        let panel = NSColorPanel.shared
        view.toolbarView.customColorClicked()
        #expect(SharedColorPanelCoordinator.shared.owner === view.toolbarView)
        let otherView = SelectionView(image: img, screenSize: CGSize(width: 200, height: 200))
        otherView.cleanup()
        #expect(SharedColorPanelCoordinator.shared.owner === view.toolbarView)
        view.cleanup()
        #expect(SharedColorPanelCoordinator.shared.owner == nil)
        #expect(!panel.isVisible)
    }

    @Test("line and highlighter support hit testing and move/scale; eraser supports single-step undo/redo")
    func lineHighlighterAndEraserEditing() {
        let line = AnnotationItem(kind: .line(start: CGPoint(x: 20, y: 20), end: CGPoint(x: 120, y: 20)))
        let highlighter = AnnotationItem(
            kind: .highlighter(points: [CGPoint(x: 30, y: 80), CGPoint(x: 130, y: 80)]),
            color: .yellow,
            lineWidth: 4,
            opacity: 0.4
        )
        let rect = AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 50, y: 120, width: 60, height: 40)),
            isFilled: true
        )

        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 70, y: 22), in: [line]) == line.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 80, y: 86), in: [highlighter]) == highlighter.id)
        #expect(AnnotationEditing.hitTestHandle(at: CGPoint(x: 120, y: 20), for: line) == .lineEnd)

        let resizedLine = AnnotationEditing.resized(line, handle: .lineEnd, to: CGPoint(x: 160, y: 40), in: bounds)
        if case let .line(start, end) = resizedLine.kind {
            #expect(start == CGPoint(x: 20, y: 20))
            #expect(end == CGPoint(x: 160, y: 40))
        } else {
            Issue.record("Expected line kind")
        }

        let movedRect = AnnotationEditing.moved(rect, by: CGPoint(x: 10, y: 10), in: bounds)
        #expect(movedRect.isFilled)

        // A single eraser drag removing multiple items produces only one undo entry
        var history = AnnotationHistory(initialAnnotations: [line, highlighter, rect])
        let baseline = history.annotations
        let removedLine = history.previewRemove(id: line.id)
        let removedHighlighter = history.previewRemove(id: highlighter.id)
        #expect(removedLine)
        #expect(removedHighlighter)
        history.commitChange(previousAnnotations: baseline)
        #expect(history.annotations.count == 1)
        #expect(history.undoCount == 1)
        let didUndo = history.undo()
        #expect(didUndo)
        #expect(history.annotations.count == 3)
        let didRedo = history.redo()
        #expect(didRedo)
        #expect(history.annotations.count == 1)
    }

    private func makeTinyTestImage() -> CGImage? {
        CGContext(
            data: nil,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 200 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage()
    }
}
