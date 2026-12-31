import AppKit
@testable import PinSnap
import Testing
import XCTest

@MainActor
struct ToolbarMouseRoutingTests {
    private struct Fixture {
        let window: NSWindow
        let view: SelectionView
        let toolbar: ToolbarView
    }

    @Test("Real window mouse events reach toolbar tools, swatches, and segments without canvas swallowing")
    func windowMouseEventsReachToolbarOptions() throws {
        let fixture = try makeFixture()
        defer { fixture.window.close() }
        let toolbar = fixture.toolbar
        toolbar.presentSubToolbar(.tool(.arrow), toggle: false)
        #expect(toolbar.presentedSubToolbar == .tool(.arrow))
        let subToolbarPanel = try #require(toolbar.subToolbarPanel)
        #expect(subToolbarPanel.isVisible)
        #expect(!subToolbarPanel.canBecomeKey)
        #expect(!subToolbarPanel.canBecomeMain)
        #expect(subToolbarPanel.level.rawValue > fixture.window.level.rawValue)
        let arrowButton = try #require(toolbar.directToolButtons[.arrow])
        arrowButton.onHoverChanged?(arrowButton, true)
        #expect(!toolbar.tooltipController.hasPendingShow)

        let colorExpectation = XCTestExpectation(description: "Color swatch action")
        let sessionColorHandler = toolbar.onSelectColor
        toolbar.onSelectColor = { color in
            sessionColorHandler?(color)
            colorExpectation.fulfill()
        }
        let secondSwatch = try #require(toolbar.colorButtons.dropFirst().first?.button)
        let swatchWindow = try #require(secondSwatch.window)
        try ToolbarTestSupport.postClick(on: secondSwatch, in: swatchWindow)
        #expect(XCTWaiter.wait(for: [colorExpectation], timeout: 2) == .completed)
        #expect(toolbar.selectedColor == .orange && fixture.view.activeColor == .orange)

        let widthExpectation = XCTestExpectation(description: "Line width segment action")
        let sessionWidthHandler = toolbar.onSelectLineWidth
        toolbar.onSelectLineWidth = { width in
            sessionWidthHandler?(width)
            widthExpectation.fulfill()
        }
        let firstSegment = toolbar.widthSegment.segmentFrame(for: 0)
        let optionsWindow = try #require(toolbar.widthSegment.window)
        try ToolbarTestSupport.postClick(
            at: NSPoint(x: firstSegment.midX, y: firstSegment.midY),
            in: toolbar.widthSegment,
            window: optionsWindow
        )
        #expect(XCTWaiter.wait(for: [widthExpectation], timeout: 2) == .completed)
        #expect(toolbar.selectedLineWidth == 2 && fixture.view.activeLineWidth == 2)

        let toolExpectation = XCTestExpectation(description: "Tool button action")
        let sessionToolHandler = toolbar.onSelectTool
        toolbar.onSelectTool = { tool in
            sessionToolHandler?(tool)
            toolExpectation.fulfill()
        }
        let eraserButton = try #require(toolbar.directToolButtons[.eraser])
        try ToolbarTestSupport.postClick(on: eraserButton, in: fixture.window)
        #expect(XCTWaiter.wait(for: [toolExpectation], timeout: 2) == .completed)
        #expect(toolbar.selectedTool == .eraser && fixture.view.activeTool == .eraser)
    }

    @Test("Real window confirm clicks fire and transparent capsule gaps stay non-interactive")
    func windowMouseEventsReachConfirmAndIgnoreGap() throws {
        let fixture = try makeFixture()
        defer { fixture.window.close() }
        let toolbar = fixture.toolbar

        let confirmExpectation = XCTestExpectation(description: "Confirm button action")
        var confirmCount = 0
        fixture.view.onConfirmCopy = {
            confirmCount += 1
            confirmExpectation.fulfill()
        }
        try ToolbarTestSupport.postClick(on: toolbar.confirmButton, in: fixture.window)
        #expect(XCTWaiter.wait(for: [confirmExpectation], timeout: 2) == .completed)
        #expect(confirmCount == 1)

        let mainRect = toolbar.convert(toolbar.mainBarContainer.bounds, from: toolbar.mainBarContainer)
        let gapLocal = NSPoint(x: mainRect.midX, y: mainRect.minY - 10)
        let gapInWindow = toolbar.convert(gapLocal, to: nil)
        let gapInView = fixture.view.convert(gapInWindow, from: nil)
        #expect(!fixture.view.isPointOverToolbar(gapInView))
        let hit = fixture.view.hitTest(gapInView)
        #expect(!ToolbarTestSupport.isDescendant(hit, of: toolbar))
    }

    @Test("Switching tools keeps the main bar size and horizontal position unchanged")
    func mainBarDoesNotMoveAcrossToolStates() throws {
        let fixture = try makeFixture()
        defer { fixture.window.close() }
        var positions: [CGRect] = []
        for tool in AnnotationTool.allCases {
            fixture.toolbar.selectedTool = tool
            fixture.view.layoutToolbar()
            fixture.toolbar.layoutSubtreeIfNeeded()
            positions.append(fixture.toolbar.mainBarContainer.convert(
                fixture.toolbar.mainBarContainer.bounds,
                to: fixture.view
            ))
        }
        let expectedSize = try #require(positions.first).size
        #expect(positions.allSatisfy { $0.size == expectedSize && abs($0.maxX - positions[0].maxX) < 0.5 })
        fixture.toolbar.selectedTool = .arrow
        let mainBefore = fixture.toolbar.mainBarContainer.convert(
            fixture.toolbar.mainBarContainer.bounds,
            to: fixture.view
        )
        fixture.toolbar.presentSubToolbar(.tool(.arrow), toggle: false)
        fixture.toolbar.layoutSubtreeIfNeeded()
        let mainWithSubToolbar = fixture.toolbar.mainBarContainer.convert(
            fixture.toolbar.mainBarContainer.bounds,
            to: fixture.view
        )
        #expect(mainWithSubToolbar == mainBefore)
    }

    @Test("Toolbar hosted by an offset overlay container routes window clicks and overlay guards")
    func offsetOverlayHostRoutesClicks() throws {
        let fixture = try makeFixture()
        defer { fixture.window.close() }
        let view = fixture.view
        let hostOriginX = view.bounds.width - 760
        let hostOrigin = CGPoint(x: hostOriginX, y: 0)
        let offsetHost = NSView(frame: CGRect(x: hostOriginX, y: 0, width: 760, height: view.bounds.height))
        view.addSubview(offsetHost)
        view.overlayHostProvider = { point in
            point.x >= hostOriginX
                ? SelectionOverlayHost(view: offsetHost, originInPrimaryLocal: hostOrigin, bounds: offsetHost.bounds)
                : nil
        }
        view.selectionRect = CGRect(x: hostOriginX + 100, y: 230, width: 300, height: 360)
        view.toolbarView.selectedTool = .arrow
        view.layoutToolbar()
        view.toolbarView.layoutSubtreeIfNeeded()

        #expect(view.toolbarView.superview === offsetHost)
        let expectation = XCTestExpectation(description: "Offset host tool click")
        let sessionToolHandler = view.toolbarView.onSelectTool
        view.toolbarView.onSelectTool = { tool in
            sessionToolHandler?(tool)
            expectation.fulfill()
        }
        let eraserButton = try #require(view.toolbarView.directToolButtons[.eraser])
        let buttonCenterInWindow = eraserButton.convert(
            NSPoint(x: eraserButton.bounds.midX, y: eraserButton.bounds.midY),
            to: nil
        )
        #expect(view.isPointOverToolbar(view.convert(buttonCenterInWindow, from: nil)))
        try ToolbarTestSupport.postClick(on: eraserButton, in: fixture.window)
        #expect(XCTWaiter.wait(for: [expectation], timeout: 2) == .completed)
        #expect(view.activeTool == .eraser)
    }

    @Test("Drawing keeps the toolbar and style sub-toolbar visible, frozen, and auto-selects the new shape")
    func drawingKeepsToolbarVisibleAndAutoSelects() throws {
        let fixture = try makeFixture()
        defer { fixture.window.close() }
        let view = fixture.view
        let toolbar = fixture.toolbar
        view.activeTool = .rectangle
        toolbar.selectedTool = .rectangle
        view.layoutToolbar()
        toolbar.presentSubToolbar(.tool(.rectangle), toggle: false)
        #expect(!toolbar.isHidden)
        #expect(toolbar.presentedSubToolbar == .tool(.rectangle))
        let frameBeforeDrag = toolbar.frame

        view.handleExternalMouseDown(atPrimaryLocal: CGPoint(x: 300, y: 300), clickCount: 1, isShiftPressed: false)
        #expect(!toolbar.isHidden)
        #expect(toolbar.presentedSubToolbar == .tool(.rectangle))
        #expect(toolbar.frame == frameBeforeDrag)

        view.handleExternalDrag(toPrimaryLocal: CGPoint(x: 380, y: 360), isShiftPressed: false)
        #expect(!toolbar.isHidden)
        #expect(toolbar.presentedSubToolbar == .tool(.rectangle))
        #expect(toolbar.frame == frameBeforeDrag)

        view.handleExternalMouseUp(atPrimaryLocal: CGPoint(x: 380, y: 360))
        #expect(!toolbar.isHidden)
        #expect(toolbar.presentedSubToolbar == .tool(.rectangle))
        #expect(view.annotations.count == 1)
        #expect(view.selectedAnnotationID == view.annotations.first?.id)
    }

    private func makeFixture() throws -> Fixture {
        let hostVisible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let windowSize = CGSize(
            width: min(1100, max(800, hostVisible.width - 80)),
            height: min(720, max(560, hostVisible.height - 100))
        )
        let window = NSWindow(
            contentRect: NSRect(
                origin: CGPoint(x: hostVisible.minX + 30, y: hostVisible.minY + 30),
                size: windowSize
            ),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = .floating
        window.isReleasedWhenClosed = false
        let view = try SelectionView(
            image: ToolbarTestSupport.makeImage(width: 1200, height: 800),
            screenSize: windowSize,
            magnifierEnabled: false
        )
        window.contentView = view
        view.selectionRect = CGRect(x: 140, y: 230, width: 680, height: 360)
        view.layoutToolbar()
        let toolbar = view.toolbarView
        toolbar.selectedTool = .arrow
        view.activeTool = .arrow
        view.layoutToolbar()
        toolbar.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        #expect(toolbar.frame.origin != .zero)
        #expect(toolbar.mainBarContainer.frame.height == 40)
        return Fixture(window: window, view: view, toolbar: toolbar)
    }
}
