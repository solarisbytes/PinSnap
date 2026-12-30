import AppKit
@testable import PinSnap
import Testing

@MainActor
struct ToolbarLayoutBoundaryTests {
    @Test("Toolbar hit testing and SelectionView guards exclude transparent gaps between capsules")
    func transparentGapIsNotInteractiveToolbar() throws {
        let toolbar = ToolbarView(frame: .zero)
        toolbar.selectedTool = .arrow
        toolbar.frame.size = toolbar.fittingSize
        toolbar.layoutSubtreeIfNeeded()

        let optionsRect = toolbar.convert(toolbar.optionsContainer.bounds, from: toolbar.optionsContainer)
        let mainRect = toolbar.convert(toolbar.mainBarContainer.bounds, from: toolbar.mainBarContainer)
        #expect(optionsRect.minY > mainRect.maxY)
        let gapPoint = NSPoint(x: mainRect.midX, y: (optionsRect.minY + mainRect.maxY) / 2)
        let mainPoint = NSPoint(x: mainRect.midX, y: mainRect.midY)
        #expect(!toolbar.containsToolbarPoint(gapPoint))
        #expect(toolbar.containsToolbarPoint(mainPoint))
        #expect(toolbar.hitTest(gapPoint) == nil)
        #expect(toolbar.hitTest(mainPoint) != nil)

        let view = try SelectionView(
            image: makeImage(width: 1200, height: 800),
            screenSize: CGSize(width: 1200, height: 800),
            magnifierEnabled: false
        )
        view.selectionRect = CGRect(x: 100, y: 100, width: 500, height: 300)
        view.layoutToolbar()
        #expect(!view.toolbarView.isHidden)
        let origin = view.toolbarView.frame.origin
        #expect(!view.isPointOverToolbar(CGPoint(x: origin.x + gapPoint.x, y: origin.y + gapPoint.y)))
        #expect(view.isPointOverToolbar(CGPoint(x: origin.x + mainPoint.x, y: origin.y + mainPoint.y)))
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
        let image = try makeImage(width: 1200, height: 800)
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

    private static let customColors = [
        SRGBColor(red: 0.11, green: 0.22, blue: 0.33),
        SRGBColor(red: 0.21, green: 0.32, blue: 0.43),
        SRGBColor(red: 0.31, green: 0.42, blue: 0.53),
        SRGBColor(red: 0.41, green: 0.52, blue: 0.63),
        SRGBColor(red: 0.51, green: 0.62, blue: 0.73)
    ]

    private func makeImage(width: Int, height: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 180, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return image
    }
}
