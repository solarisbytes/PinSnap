import AppKit
@testable import PinSnap
import Testing

@MainActor
struct ToolbarLayoutBoundaryTests {
    @Test("Toolbar hit testing and SelectionView guards exclude transparent gaps between capsules")
    func transparentGapIsNotInteractiveToolbar() throws {
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 900, height: 500))
        let toolbar = ToolbarView(frame: .zero)
        toolbar.selectedTool = .arrow
        toolbar.frame.size = toolbar.fittingSize
        host.addSubview(toolbar)
        toolbar.frame.origin = CGPoint(x: 173, y: 91)
        toolbar.layoutSubtreeIfNeeded()

        let optionsRect = toolbar.convert(toolbar.optionsContainer.bounds, from: toolbar.optionsContainer)
        let mainRect = toolbar.convert(toolbar.mainBarContainer.bounds, from: toolbar.mainBarContainer)
        #expect(optionsRect.minY > mainRect.maxY)
        let gapLocal = NSPoint(x: mainRect.midX, y: (optionsRect.minY + mainRect.maxY) / 2)
        let mainLocal = NSPoint(x: mainRect.midX, y: mainRect.midY)
        let gapInHost = toolbar.convert(gapLocal, to: host)
        let mainInHost = toolbar.convert(mainLocal, to: host)
        #expect(!toolbar.containsToolbarPoint(gapLocal))
        #expect(toolbar.containsToolbarPoint(mainLocal))
        #expect(host.hitTest(gapInHost).flatMap { ToolbarTestSupport.isDescendant($0, of: toolbar) } == false)
        #expect(host.hitTest(mainInHost).flatMap { ToolbarTestSupport.isDescendant($0, of: toolbar) } == true)

        let view = try SelectionView(
            image: ToolbarTestSupport.makeImage(width: 1200, height: 800),
            screenSize: CGSize(width: 1200, height: 800),
            magnifierEnabled: false
        )
        view.selectionRect = CGRect(x: 100, y: 100, width: 500, height: 300)
        view.layoutToolbar()
        #expect(!view.toolbarView.isHidden)
        let origin = view.toolbarView.frame.origin
        #expect(!view.isPointOverToolbar(CGPoint(x: origin.x + gapLocal.x, y: origin.y + gapLocal.y)))
        #expect(view.isPointOverToolbar(CGPoint(x: origin.x + mainLocal.x, y: origin.y + mainLocal.y)))
    }

    @Test("Tooltip placement avoids the whole two-capsule toolbar and flips near screen edges")
    func tooltipAvoidsStyleCapsule() {
        let visible = CGRect(x: -1440, y: 40, width: 1280, height: 720)
        let tipSize = CGSize(width: 110, height: 24)
        let occupied = CGRect(x: -900, y: 400, width: 620, height: 88)
        let mainButton = CGRect(x: -600, y: 402, width: 30, height: 30)

        let below = ToolbarTooltipPolicy.preferredFrame(
            tooltipSize: tipSize,
            anchorRect: mainButton,
            in: visible,
            avoidingRect: occupied
        )
        #expect(!below.intersects(occupied))
        #expect(below.maxY <= occupied.minY - 5)
        #expect(visible.contains(below))

        let bottomOccupied = CGRect(x: -900, y: 48, width: 620, height: 88)
        let bottomButton = CGRect(x: -600, y: 50, width: 30, height: 30)
        let flipped = ToolbarTooltipPolicy.preferredFrame(
            tooltipSize: tipSize,
            anchorRect: bottomButton,
            in: visible,
            avoidingRect: bottomOccupied
        )
        #expect(!flipped.intersects(bottomOccupied))
        #expect(flipped.minY >= bottomOccupied.maxY + 5)
        #expect(visible.contains(flipped))
    }

    @Test("Tooltip controller converts nested toolbar bounds before converting to screen coordinates")
    func tooltipControllerUsesWindowCoordinates() throws {
        let hostVisible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let windowSize = CGSize(
            width: min(1000, max(120, hostVisible.width - 40)),
            height: min(650, max(120, hostVisible.height - 40))
        )
        let windowOrigin = CGPoint(x: hostVisible.minX + 20, y: hostVisible.minY + 20)
        let window = NSWindow(
            contentRect: NSRect(origin: windowOrigin, size: windowSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer {
            window.close()
        }
        let host = try #require(window.contentView)
        let toolbar = ToolbarView(frame: .zero)
        toolbar.selectedTool = .arrow
        toolbar.frame.size = toolbar.fittingSize
        toolbar.frame.origin = CGPoint(x: 24, y: 40)
        host.addSubview(toolbar)
        window.orderFrontRegardless()
        window.displayIfNeeded()
        toolbar.layoutSubtreeIfNeeded()
        let anchor = try #require(toolbar.directToolButtons[.arrow])

        toolbar.tooltipController.present(text: "Arrow", for: anchor)
        defer { toolbar.tooltipController.cleanup() }
        let tipPanel = try #require(toolbar.tooltipController.panel)
        let toolbarOnScreen = window.convertToScreen(toolbar.convert(toolbar.bounds, to: nil))
        #expect(!tipPanel.frame.intersects(toolbarOnScreen))
        let visibleFrame = window.screen?.visibleFrame ?? CGRect.infinite
        #expect(visibleFrame.contains(tipPanel.frame))
    }

    @Test("Custom palette size changes notify capture and pin hosts and clear on cleanup")
    func customPaletteResizeNotifiesHosts() throws {
        let image = try ToolbarTestSupport.makeImage(width: 1200, height: 800)
        let view = SelectionView(image: image, screenSize: CGSize(width: 1200, height: 800), magnifierEnabled: false)
        view.selectionRect = CGRect(x: 100, y: 100, width: 500, height: 300)
        view.layoutToolbar()

        view.toolbarView.customPalette = [Self.customColors[0]]
        view.toolbarView.rebuildColorSwatches()
        #expect(abs(view.toolbarView.frame.width - view.toolbarView.fittingSize.width) < 1)

        let pinToolbar = ToolbarView(frame: .zero, mode: .pinAnnotation)
        pinToolbar.selectedTool = .rectangle
        let pinCanvas = PinAnnotationCanvasView(
            baseImage: image,
            logicalSize: CGSize(width: 600, height: 400),
            toolbarView: pinToolbar
        )
        var resizeCount = 0
        pinCanvas.onToolbarSizeDidChange = { resizeCount += 1 }
        pinToolbar.customPalette = Array(Self.customColors.prefix(5))
        pinToolbar.rebuildColorSwatches()
        #expect(resizeCount == 1)
        #expect(pinToolbar.fittingSize.width <= 900)
        pinToolbar.cleanup()
        pinToolbar.rebuildColorSwatches()
        #expect(resizeCount == 1)
    }

    @Test("Dark appearance, icon segment accessibility, and max palette bounds hold for every tool")
    func darkAppearanceAccessibilityAndToolBounds() {
        let toolbar = ToolbarView(frame: .zero)
        toolbar.customPalette = Self.customColors
        toolbar.rebuildColorSwatches()
        #expect(toolbar.appearance?.name == NSAppearance.Name.darkAqua)
        #expect(toolbar.lineStyleSegment.toolTip?.isEmpty == false)

        for segment in 0 ..< toolbar.widthSegment.segmentCount {
            #expect(toolbar.widthSegment.image(forSegment: segment)?.accessibilityDescription?.isEmpty == false)
        }
        for segment in 0 ..< toolbar.lineStyleSegment.segmentCount {
            #expect(toolbar.lineStyleSegment.image(forSegment: segment)?.accessibilityDescription?.isEmpty == false)
        }

        let bounds = CGRect(x: -1440, y: 0, width: 1280, height: 800)
        for tool in AnnotationTool.allCases {
            toolbar.selectedTool = tool
            let size = toolbar.fittingSize
            #expect(size.width < 900)
            let selection = CGRect(x: -1410, y: 20, width: 40, height: 40)
            let frame = ToolbarView.preferredFrame(toolbarSize: size, forSelection: selection, in: bounds)
            #expect(bounds.contains(frame), "Placement must stay inside bounds for \(tool)")
        }
    }

    @Test("Toolbar layout specs use fixed icon slots, three main separators, and visible custom color artwork")
    func toolbarVisualGeometrySpecsHold() {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.selectedTool = .arrow
        toolbar.frame.size = toolbar.fittingSize
        toolbar.layoutSubtreeIfNeeded()
        #expect(toolbar.directToolButtons[.arrow]?.preferredButtonSize == CGSize(width: 32, height: 30))
        #expect(toolbar.groupToolButtons[.shape]?.preferredButtonSize == CGSize(width: 34, height: 30))
        #expect(toolbar.confirmButton.frame.size == CGSize(width: 32, height: 30))
        #expect(toolbar.stackView.arrangedSubviews.compactMap { $0 as? ToolbarButtonSlotView }.count >= 14)
        #expect(toolbar.customColorButton.image != nil)
        #expect(toolbar.customColorButton.superview?.superview === toolbar.paletteStack)
        #expect(toolbar.stackView.arrangedSubviews.filter { $0.frame.width == 1 }.count == 3)
        #expect(toolbar.paletteSeparator.isHidden == false)
        #expect(toolbar.resetSeparator.isHidden == false)
        for tool in AnnotationTool.allCases {
            toolbar.selectedTool = tool
            toolbar.frame.size = toolbar.fittingSize
            toolbar.layoutSubtreeIfNeeded()
            #expect(toolbar.mainBarContainer.frame.size == CGSize(width: 624, height: 40))
        }
    }

    private static let customColors = [
        SRGBColor(red: 0.11, green: 0.22, blue: 0.33),
        SRGBColor(red: 0.21, green: 0.32, blue: 0.43),
        SRGBColor(red: 0.31, green: 0.42, blue: 0.53),
        SRGBColor(red: 0.41, green: 0.52, blue: 0.63),
        SRGBColor(red: 0.51, green: 0.62, blue: 0.73)
    ]
}
