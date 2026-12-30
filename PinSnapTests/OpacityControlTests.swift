import AppKit
@testable import PinSnap
import Testing

@MainActor
struct OpacityControlTests {
    @Test("Opacity control is a layer-backed button opening a vertical slider popover")
    func opacityButtonAndSliderPopover() {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.selectedTool = .text
        #expect(!toolbar.opacityButton.isHidden)
        #expect(toolbar.opacityButton.layer?.backgroundColor != nil)
        #expect(toolbar.opacityButton.layer?.cornerRadius == HUDStyle.Radius.small)
        #expect(toolbar.opacityButton.layer?.masksToBounds == true)
        #expect(toolbar.opacityButton.attributedTitle.string == "100%")
        #expect(toolbar.opacityPopover.behavior == .transient)
        #expect(toolbar.opacityPopover.delegate === toolbar)
        #expect(toolbar.opacityPopoverController.slider.isVertical)

        var received: [CGFloat] = []
        toolbar.onSelectOpacity = { received.append($0) }
        toolbar.applyOpacityValue(0.6)
        #expect(toolbar.selectedOpacity == 0.6)
        #expect(toolbar.opacityButton.attributedTitle.string == "60%")
        #expect(toolbar.opacityPopoverController.valueLabel.stringValue == "60%")
        #expect(toolbar.opacityPopoverController.slider.doubleValue == 60)
        #expect(received == [0.6])

        var ended = 0
        toolbar.onEndOpacityAdjustment = { ended += 1 }
        toolbar.popoverDidClose(Notification(name: NSPopover.didCloseNotification, object: toolbar.opacityPopover))
        #expect(ended == 1)

        toolbar.selectedTool = .mosaic
        #expect(toolbar.opacityButton.isHidden)
    }

    @Test("Vertical opacity slider clamps range and reports continuous values")
    func verticalOpacitySlider() {
        let controller = OpacityPopoverController()
        controller.loadViewIfNeeded()
        #expect(controller.slider.isVertical)
        #expect(controller.slider.minValue == 10)
        #expect(controller.slider.maxValue == 100)
        #expect(controller.slider.isContinuous)

        controller.setValue(0.6)
        #expect(controller.valueLabel.stringValue == "60%")
        #expect(controller.slider.doubleValue == 60)
        #expect(!controller.slider.isTrackingPointer)

        var values: [CGFloat] = []
        var ended = 0
        controller.onValueChanged = { values.append($0) }
        controller.onEditingEnded = { ended += 1 }
        controller.slider.doubleValue = 35
        if let action = controller.slider.action, let target = controller.slider.target {
            NSApp.sendAction(action, to: target, from: controller.slider)
        }
        #expect(values.count == 1)
        #expect(abs(values[0] - 0.35) < 0.001)
        #expect(controller.valueLabel.stringValue == "35%")
        #expect(ended == 1)
    }

    @Test("opacity slider updates selected annotations with one undo step and updates defaults")
    func opacitySliderUpdatesSelectionAndDefaults() throws {
        let img = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let view = SelectionView(image: img, screenSize: CGSize(width: 200, height: 200))
        view.annotationState.tool = .text
        view.toolbarView.selectedTool = .text
        view.toolbarView.applyOpacityValue(0.4)
        #expect(view.activeOpacity == 0.4)
        #expect(view.toolbarView.selectedOpacity == 0.4)
        #expect(view.toolbarView.opacityButton.attributedTitle.string == "40%")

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
