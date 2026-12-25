import AppKit
import CoreGraphics
@testable import PinSnap
import Testing

@MainActor
struct AnnotationParityTests {
    private struct DraftCase {
        let tool: AnnotationTool
        let start: CGPoint
        let end: CGPoint
        let points: [CGPoint]
        let isShiftPressed: Bool
    }

    private func makeImage(width: Int = 400, height: Int = 300) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    private func makeEditors(
        image: CGImage,
        bounds: CGSize
    ) -> (selection: SelectionView, pinCanvas: PinAnnotationCanvasView) {
        let selection = SelectionView(image: image, screenSize: bounds, magnifierEnabled: false)
        let pinCanvas = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: bounds,
            toolbarView: ToolbarView(frame: .zero, mode: .pinAnnotation)
        )
        return (selection, pinCanvas)
    }

    private func makeState(tool: AnnotationTool) -> AnnotationToolState {
        var state = AnnotationToolState(tool: tool)
        state.color = .blue
        state.lineWidth = 6
        state.opacity = 0.6
        state.highlighterOpacity = 1.0
        state.lineStyle = .dashed
        state.arrowStyle = .double
        state.shapeFilled = true
        state.textBackgroundEnabled = true
        state.textStrokeEnabled = true
        state.magnifierFactor = 3.0
        state.magnifierShape = .square
        state.magnifierConnectorEnabled = true
        return state
    }

    private func draftCases() -> [DraftCase] {
        let start = CGPoint(x: 20, y: 20)
        let end = CGPoint(x: 90, y: 70)
        let points = [start, CGPoint(x: 55, y: 45), end]
        return [
            DraftCase(tool: .rectangle, start: start, end: end, points: [], isShiftPressed: false),
            DraftCase(tool: .arrow, start: start, end: end, points: [], isShiftPressed: true),
            DraftCase(tool: .highlighter, start: start, end: end, points: points, isShiftPressed: false),
            DraftCase(tool: .magnifier, start: start, end: end, points: [], isShiftPressed: false)
        ]
    }

    @Test("capture and pin re-annotation produce identical annotation models for the same tool and input")
    func annotationItemParityAcrossEditors() throws {
        let image = try makeImage()
        let bounds = CGSize(width: 200, height: 150)
        let editors = makeEditors(image: image, bounds: bounds)
        defer {
            editors.selection.cleanup()
            editors.pinCanvas.cleanup()
        }
        let state = makeState(tool: .magnifier)
        editors.selection.annotationState = state
        editors.pinCanvas.annotationState = state

        for draft in draftCases() {
            let fromSelection = try #require(editors.selection.makeAnnotationItem(
                tool: draft.tool,
                start: draft.start,
                end: draft.end,
                points: draft.points,
                isShiftPressed: draft.isShiftPressed
            ))
            let fromPin = try #require(editors.pinCanvas.makeAnnotationItem(
                tool: draft.tool,
                start: draft.start,
                end: draft.end,
                points: draft.points,
                isShiftPressed: draft.isShiftPressed
            ))
            #expect(fromSelection.kind == fromPin.kind, "Geometry for tool \(draft.tool) should match")
            #expect(fromSelection.color == fromPin.color)
            #expect(fromSelection.lineWidth == fromPin.lineWidth)
            #expect(fromSelection.opacity == fromPin.opacity)
            #expect(fromSelection.lineStyle == fromPin.lineStyle)
            #expect(fromSelection.arrowStyle == fromPin.arrowStyle)
            #expect(fromSelection.textStyle == fromPin.textStyle)
            #expect(fromSelection.isFilled == fromPin.isFilled)
        }

        let selectionTextStyle = editors.selection.currentTextStyle()
        let pinTextStyle = editors.pinCanvas.currentTextStyle()
        #expect(selectionTextStyle == pinTextStyle)
        #expect(selectionTextStyle.backgroundColor != nil)
        #expect(selectionTextStyle.strokeWidth > 0)
    }

    @Test("Highlighter opacity cap is unified at 100% in both editors")
    func highlighterOpacityUpperBoundParity() throws {
        let image = try makeImage()
        let bounds = CGSize(width: 120, height: 80)
        let editors = makeEditors(image: image, bounds: bounds)
        defer {
            editors.selection.cleanup()
            editors.pinCanvas.cleanup()
        }

        var state = AnnotationToolState(tool: .highlighter)
        state.highlighterOpacity = 1.0
        editors.selection.annotationState = state
        editors.pinCanvas.annotationState = state
        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 80, y: 30)]

        let selectionItem = try #require(editors.selection.makeAnnotationItem(
            tool: .highlighter,
            start: points[0],
            end: points[1],
            points: points
        ))
        let pinItem = try #require(editors.pinCanvas.makeAnnotationItem(
            tool: .highlighter,
            start: points[0],
            end: points[1],
            points: points,
            isShiftPressed: false
        ))
        #expect(selectionItem.opacity == 1.0)
        #expect(pinItem.opacity == 1.0)
        #expect(AnnotationEditing.clampedOpacity(2.0) == 1.0)
    }
}
