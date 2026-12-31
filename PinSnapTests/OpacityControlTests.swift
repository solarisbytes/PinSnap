import AppKit
@testable import PinSnap
import Testing

@MainActor
struct OpacityControlTests {
    @Test("Opacity control is an inline horizontal slider inside the sub-toolbar")
    func opacityInlineControl() {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.selectedTool = .text
        toolbar.presentSubToolbar(.tool(.text), toggle: false)
        #expect(!toolbar.opacityControl.isHidden)
        #expect(toolbar.opacityControl.layer?.backgroundColor != nil)
        #expect(toolbar.opacityControl.layer?.cornerRadius == HUDStyle.Radius.small)
        #expect(toolbar.opacityControl.layer?.masksToBounds == true)
        #expect(toolbar.opacityValueLabel.stringValue == "100%")
        #expect(!toolbar.opacitySlider.isVertical)
        #expect(toolbar.opacitySlider.minValue == 10)
        #expect(toolbar.opacitySlider.maxValue == 100)
        #expect(toolbar.opacitySlider.isContinuous)

        var received: [CGFloat] = []
        toolbar.onSelectOpacity = { received.append($0) }
        toolbar.applyOpacityValue(0.6)
        #expect(toolbar.selectedOpacity == 0.6)
        #expect(toolbar.opacityValueLabel.stringValue == "60%")
        #expect(toolbar.opacitySlider.doubleValue == 60)
        #expect(received == [0.6])

        var ended = 0
        toolbar.onEndOpacityAdjustment = { ended += 1 }
        toolbar.opacitySlider.doubleValue = 35
        toolbar.opacitySliderChanged(toolbar.opacitySlider)
        #expect(abs(toolbar.selectedOpacity - 0.35) < 0.001)
        #expect(toolbar.opacityValueLabel.stringValue == "35%")
        #expect(ended == 1)

        toolbar.selectedTool = .mosaic
        #expect(toolbar.opacityControl.isHidden)
    }

    @Test("Opacity slider clamps range and reports continuous values")
    func horizontalOpacitySliderClamps() {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.selectedTool = .text
        toolbar.presentSubToolbar(.tool(.text), toggle: false)
        let slider = toolbar.opacitySlider
        #expect(!slider.isVertical)
        #expect(slider.minValue == 10)
        #expect(slider.maxValue == 100)
        #expect(slider.isContinuous)

        toolbar.applyOpacityValue(0.6)
        #expect(toolbar.opacityValueLabel.stringValue == "60%")
        #expect(slider.doubleValue == 60)
        #expect(!slider.isTrackingPointer)

        var values: [CGFloat] = []
        var ended = 0
        toolbar.onSelectOpacity = { values.append($0) }
        toolbar.onEndOpacityAdjustment = { ended += 1 }
        slider.doubleValue = 35
        toolbar.opacitySliderChanged(slider)
        #expect(values.count == 1)
        #expect(abs(values[0] - 0.35) < 0.001)
        #expect(toolbar.opacityValueLabel.stringValue == "35%")
        #expect(ended == 1)

        toolbar.applyOpacityValue(0.01)
        #expect(toolbar.selectedOpacity == 0.1)
        toolbar.applyOpacityValue(2.0)
        #expect(toolbar.selectedOpacity == 1.0)
    }

    @Test("opacity slider updates selected annotations with one undo step and updates defaults")
    func opacitySliderUpdatesSelectionAndDefaults() throws {
        let img = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let view = SelectionView(image: img, screenSize: CGSize(width: 200, height: 200))
        view.annotationState.tool = .text
        view.toolbarView.selectedTool = .text
        view.toolbarView.presentSubToolbar(.tool(.text), toggle: false)
        view.toolbarView.applyOpacityValue(0.4)
        #expect(view.activeOpacity == 0.4)
        #expect(view.toolbarView.selectedOpacity == 0.4)
        #expect(view.toolbarView.opacityValueLabel.stringValue == "40%")

        let textItem = AnnotationItem(kind: .text(origin: CGPoint(x: 10, y: 10), content: "Hi", fontSize: 16))
        view.history.append(textItem)
        view.selectedAnnotationID = textItem.id
        let undoBefore = view.history.undoCount
        view.opacityScrollBaseline = view.history.annotations
        view.opacityScrollCommitWorkItem = DispatchWorkItem {}
        view.toolbarView.applyOpacityValue(0.5)
        #expect(view.opacityScrollCommitWorkItem == nil)
        view.toolbarView.applyOpacityValue(0.8)
        #expect(view.selectedAnnotation?.opacity == 0.8)
        #expect(view.history.undoCount == undoBefore)
        view.toolbarView.onEndOpacityAdjustment?()
        #expect(view.history.undoCount == undoBefore + 1)
        let didUndo = view.history.undo()
        #expect(didUndo)
        #expect(view.selectedAnnotation?.opacity == 1.0)

        view.selectedAnnotationID = nil
        view.annotationState.tool = .highlighter
        view.toolbarView.selectedTool = .highlighter
        view.toolbarView.applyOpacityValue(0.6)
        #expect(view.activeHighlighterOpacity == 0.6)
        #expect(view.activeOpacity == 0.4)
    }
}
