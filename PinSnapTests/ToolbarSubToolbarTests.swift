import AppKit
@testable import PinSnap
import Testing

@MainActor
struct ToolbarSubToolbarTests {
    @MainActor
    @Test("Direct shape tools, group variants, and more open contextual sub-toolbars")
    func subToolbarInteractions() throws {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        let rectangleButton = try #require(toolbar.directToolButtons[.rectangle])
        toolbar.toolButtonClicked(rectangleButton)
        #expect(toolbar.selectedTool == .rectangle)
        #expect(toolbar.presentedSubToolbar == .tool(.rectangle))
        #expect(!toolbar.optionsContainer.isHidden)
        toolbar.toolButtonClicked(rectangleButton)
        #expect(toolbar.presentedSubToolbar == nil)
        #expect(toolbar.optionsContainer.isHidden)

        toolbar.selectedTool = .select
        let extrasButton = try #require(toolbar.groupToolButtons[.extras])
        toolbar.groupButtonClicked(extrasButton)
        #expect(toolbar.selectedTool == .select)
        #expect(toolbar.presentedSubToolbar == .group(.extras))
        #expect(!toolbar.variantContainer.isHidden)
        let stepButton = try #require(toolbar.variantButtons[.stepCounter])
        toolbar.subToolbarVariantClicked(stepButton)
        #expect(toolbar.selectedTool == .stepCounter)
        #expect(toolbar.presentedSubToolbar == .group(.extras))

        toolbar.selectedTool = .select
        let brushButton = try #require(toolbar.groupToolButtons[.brush])
        toolbar.groupButtonClicked(brushButton)
        let highlighterButton = try #require(toolbar.variantButtons[.highlighter])
        toolbar.subToolbarVariantClicked(highlighterButton)
        #expect(toolbar.selectedTool == .highlighter)
        #expect(toolbar.presentedSubToolbar == .group(.brush))

        toolbar.moreButtonClicked(toolbar.moreButton)
        #expect(toolbar.presentedSubToolbar == .more)
        #expect(!toolbar.moreContainer.isHidden)
        #expect(toolbar.optionsContainer.isHidden)
    }

    @MainActor
    @Test("Group buttons select their remembered tool and export style updates the more status dot")
    func groupButtonAndExportStyleWiring() throws {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)

        // Clicking an inactive non-extras group button selects its remembered tool and opens its sub-toolbar.
        toolbar.selectedTool = .select
        var selectedFromCallback: AnnotationTool?
        toolbar.onSelectTool = { selectedFromCallback = $0 }
        let brushButton = try #require(toolbar.groupToolButtons[.brush])
        toolbar.groupButtonClicked(brushButton)
        #expect(toolbar.selectedTool == .freehand)
        #expect(selectedFromCallback == .freehand)
        #expect(toolbar.presentedSubToolbar == .group(.brush))
        toolbar.groupButtonClicked(brushButton)
        #expect(toolbar.presentedSubToolbar == nil)

        // Toggling export style updates moreButton status dot.
        toolbar.selectedAspectRatio = .free
        #expect(!toolbar.moreButton.showsStatusDot)
        toolbar.exportStyleClicked()
        #expect(toolbar.isExportStyleEnabled)
        #expect(toolbar.moreButton.showsStatusDot)
    }

    @MainActor
    @Test("Escape closes the sub-toolbar before cancelling capture or pin annotation")
    func escapeDismissesSubToolbarFirst() throws {
        let image = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let view = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        defer { view.cleanup() }
        view.toolbarView.selectedTool = .arrow
        view.toolbarView.presentSubToolbar(.tool(.arrow), toggle: false)
        var cancelled = 0
        view.onCancel = { cancelled += 1 }

        view.handleEscapeKey()
        #expect(view.toolbarView.presentedSubToolbar == nil)
        #expect(cancelled == 0)
        view.handleEscapeKey()
        #expect(cancelled == 1)

        let pinToolbar = ToolbarView(frame: .zero, mode: .pinAnnotation)
        let canvas = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: CGSize(width: 200, height: 200),
            toolbarView: pinToolbar
        )
        defer { canvas.cleanup() }
        pinToolbar.selectedTool = .arrow
        pinToolbar.presentSubToolbar(.tool(.arrow), toggle: false)
        var pinCancelled = 0
        canvas.onCancel = { pinCancelled += 1 }
        let escEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: 53
        ))
        #expect(canvas.handleAnnotationKeyEvent(escEvent))
        #expect(pinToolbar.presentedSubToolbar == nil)
        #expect(pinCancelled == 0)
        #expect(canvas.handleAnnotationKeyEvent(escEvent))
        #expect(pinCancelled == 1)
    }

    @MainActor
    @Test("Non-styled annotations and text editing do not open or keep an empty sub-toolbar")
    func nonStyledSelectionAndTextEditingKeepSubToolbarClosed() throws {
        let image = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let view = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        defer { view.cleanup() }
        view.toolbarView.selectedTool = .select
        view.selectionRect = CGRect(x: 0, y: 0, width: 200, height: 200)

        let mosaic = AnnotationItem(kind: .mosaic(rect: CGRect(x: 20, y: 20, width: 60, height: 40)))
        view.history.append(mosaic)
        view.selectedAnnotationID = mosaic.id
        #expect(view.toolbarView.inspectedAnnotationTool == .mosaic)
        #expect(view.toolbarView.presentedSubToolbar == nil)

        let text = AnnotationItem(kind: .text(origin: CGPoint(x: 30, y: 30), content: "Hi", fontSize: 18))
        view.history.append(text)
        view.selectedAnnotationID = text.id
        #expect(view.toolbarView.presentedSubToolbar == .tool(.text))
        view.beginTextInput(at: CGPoint(x: 30, y: 30), editing: text)
        #expect(view.toolbarView.presentedSubToolbar == nil)
    }

    @MainActor
    @Test("Pin move gestures keep the selected annotation style sub-toolbar while main finish actions dismiss it")
    func moveAndMainActionsDismissSubToolbar() throws {
        let image = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let toolbar = ToolbarView(frame: .zero, mode: .pinAnnotation)
        let canvas = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: CGSize(width: 200, height: 200),
            toolbarView: toolbar
        )
        defer { canvas.cleanup() }
        canvas.annotationState.tool = .select
        toolbar.selectedTool = .select
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 40, y: 40, width: 60, height: 40)))
        canvas.history.append(item)
        canvas.handleMouseDown(at: CGPoint(x: 60, y: 60), clickCount: 1, isShiftPressed: false)
        #expect(canvas.selectedAnnotationID == item.id)
        #expect(toolbar.presentedSubToolbar == .tool(.rectangle))

        let captureToolbar = ToolbarView(frame: .zero, mode: .capture)
        captureToolbar.selectedTool = .arrow
        captureToolbar.presentSubToolbar(.tool(.arrow), toggle: false)
        var ocrRequested = 0
        captureToolbar.onOCR = { ocrRequested += 1 }
        captureToolbar.ocrClicked()
        #expect(captureToolbar.presentedSubToolbar == nil)
        #expect(ocrRequested == 1)
    }

    @MainActor
    @Test("Selecting an annotation restores its style sub-toolbar after interaction, while Escape keeps it closed")
    func inspectedAnnotationSubToolbarRestoresAndRespectsEscape() throws {
        let image = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let view = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        defer { view.cleanup() }
        view.selectionRect = CGRect(x: 0, y: 0, width: 200, height: 200)
        view.toolbarView.selectedTool = .select
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 40, y: 40, width: 60, height: 40)))
        view.history.append(item)
        view.selectedAnnotationID = item.id
        #expect(view.toolbarView.presentedSubToolbar == .tool(.rectangle))

        view.handleEscapeKey()
        #expect(view.selectedAnnotationID == nil)
        #expect(view.toolbarView.presentedSubToolbar == nil)
        view.layoutToolbar()
        #expect(view.toolbarView.presentedSubToolbar == nil)

        view.selectedAnnotationID = item.id
        #expect(view.toolbarView.presentedSubToolbar == .tool(.rectangle))
        view.selectedAnnotationID = nil
        #expect(view.toolbarView.presentedSubToolbar == nil)
    }

    @MainActor
    @Test("Clicking a direct tool while inspecting the same annotation opens its style sub-toolbar")
    func directToolClickDoesNotToggleInspectedSubToolbarClosed() throws {
        let image = try ToolbarTestSupport.makeImage(width: 200, height: 200)
        let view = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        defer { view.cleanup() }
        view.selectionRect = CGRect(x: 0, y: 0, width: 200, height: 200)
        view.toolbarView.selectedTool = .select
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 40, y: 40, width: 60, height: 40)))
        view.history.append(item)
        view.selectedAnnotationID = item.id
        #expect(view.toolbarView.presentedSubToolbar == .tool(.rectangle))

        let rectangleButton = try #require(view.toolbarView.directToolButtons[.rectangle])
        view.toolbarView.toolButtonClicked(rectangleButton)
        #expect(view.toolbarView.selectedTool == .rectangle)
        #expect(view.toolbarView.presentedSubToolbar == .tool(.rectangle))
    }

    @MainActor
    @Test("More sub-toolbar buttons apply aspect ratio and export style; privacy shows only variants")
    func moreButtonsAndPrivacyVariantOnly() throws {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.moreButtonClicked(toolbar.moreButton)
        #expect(toolbar.presentedSubToolbar == .more)
        #expect(!toolbar.moreContainer.isHidden)
        #expect(toolbar.aspectRatioButtons.count == SelectionAspectRatio.allCases.count)

        var ratioFromCallback: SelectionAspectRatio?
        toolbar.onSelectAspectRatio = { ratioFromCallback = $0 }
        let ratioIndex = try #require(SelectionAspectRatio.allCases.firstIndex(of: .sixteenNine))
        toolbar.aspectRatioButtonClicked(toolbar.aspectRatioButtons[ratioIndex])
        #expect(toolbar.selectedAspectRatio == .sixteenNine)
        #expect(ratioFromCallback == .sixteenNine)

        toolbar.exportStyleClicked()
        #expect(toolbar.isExportStyleEnabled)

        toolbar.selectedTool = .select
        let privacyButton = try #require(toolbar.groupToolButtons[.privacy])
        toolbar.groupButtonClicked(privacyButton)
        #expect(toolbar.presentedSubToolbar == .group(.privacy))
        #expect(!toolbar.variantContainer.isHidden)
        #expect(toolbar.optionsContainer.isHidden)
        #expect(toolbar.moreContainer.isHidden)
    }

    @MainActor
    @Test("Sub-toolbar resolves appropriate cursor across buttons, swatches, segments, slider, and padding")
    func subToolbarCursorResolutionAcrossControls() throws {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        let content = toolbar.subToolbarContentView
        let brushButton = try #require(toolbar.groupToolButtons[.brush])
        toolbar.groupButtonClicked(brushButton)
        content.frame = CGRect(origin: .zero, size: content.fittingSize)
        content.layoutSubtreeIfNeeded()

        func center(of view: NSView) -> CGPoint {
            content.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), from: view)
        }

        // Background padding stays arrow.
        #expect(content.cursorKind(at: CGPoint(x: 2, y: 2)) == .arrow)

        // Variant icon button, swatch, palette, and reset buttons resolve pointingHand when enabled, arrow when
        // disabled.
        let variant = try #require(toolbar.variantButtons[.freehand])
        #expect(content.cursorKind(at: center(of: variant)) == .pointingHand)
        variant.isEnabled = false
        #expect(content.cursorKind(at: center(of: variant)) == .arrow)
        variant.isEnabled = true

        let swatch = try #require(toolbar.colorButtons.first?.button)
        #expect(content.cursorKind(at: center(of: swatch)) == .pointingHand)
        swatch.isEnabled = false
        #expect(content.cursorKind(at: center(of: swatch)) == .arrow)
        swatch.isEnabled = true

        #expect(content.cursorKind(at: center(of: toolbar.customColorButton)) == .pointingHand)
        #expect(content.cursorKind(at: center(of: toolbar.resetStyleButton)) == .pointingHand)

        // Segmented control resolves per-segment enabled state.
        let firstSegRect = toolbar.widthSegment.segmentFrame(for: 0)
        let segPoint = content.convert(CGPoint(x: firstSegRect.midX, y: firstSegRect.midY), from: toolbar.widthSegment)
        #expect(content.cursorKind(at: segPoint) == .pointingHand)
        toolbar.widthSegment.setEnabled(false, forSegment: 0)
        #expect(content.cursorKind(at: segPoint) == .arrow)
        toolbar.widthSegment.setEnabled(true, forSegment: 0)

        // Slider is clickable (pointingHand), while value label beside it stays arrow.
        #expect(content.cursorKind(at: center(of: toolbar.opacitySlider)) == .pointingHand)
        #expect(content.cursorKind(at: center(of: toolbar.opacityValueLabel)) == .arrow)

        // More row text chip button resolves pointingHand when enabled, arrow when disabled.
        toolbar.moreButtonClicked(toolbar.moreButton)
        content.frame = CGRect(origin: .zero, size: content.fittingSize)
        content.layoutSubtreeIfNeeded()
        #expect(content.cursorKind(at: center(of: toolbar.exportStyleButton)) == .pointingHand)
        toolbar.exportStyleButton.isEnabled = false
        #expect(content.cursorKind(at: center(of: toolbar.exportStyleButton)) == .arrow)
    }
}
