import AppKit
@testable import PinSnap
import Testing

struct ToolbarUXTests {
    @Test("ToolbarToolGroup partitions non-direct tools without overlap")
    func toolGroupPartitioning() {
        var seen: [AnnotationTool: Int] = [:]
        for group in ToolbarToolGroup.allCases {
            #expect(!group.tools.isEmpty)
            for tool in group.tools {
                seen[tool, default: 0] += 1
            }
        }
        for (tool, count) in seen {
            #expect(count == 1, "Tool \(tool) should belong to exactly one group")
        }
        #expect(ToolbarToolGroup.group(containing: .ellipse) == .shape)
        #expect(ToolbarToolGroup.group(containing: .roundedRectangle) == .shape)
        #expect(ToolbarToolGroup.group(containing: .highlighter) == .brush)
        #expect(ToolbarToolGroup.group(containing: .blur) == .privacy)
        #expect(ToolbarToolGroup.group(containing: .magnifier) == .extras)
        #expect(ToolbarToolGroup.group(containing: .select) == nil)
        #expect(ToolbarToolGroup.group(containing: .arrow) == nil)
        #expect(ToolbarToolGroup.group(containing: .text) == nil)
        #expect(ToolbarToolGroup.group(containing: .eraser) == nil)
        #expect(ToolbarToolGroup.extras.alwaysOpensMenuOnClick)
        #expect(!ToolbarToolGroup.shape.alwaysOpensMenuOnClick)
    }

    @Test("ToolbarTooltipPolicy uses initial delay when cold and short delay during warm switch")
    func tooltipDelayPolicy() {
        #expect(ToolbarTooltipPolicy.delay(sinceLastHidden: nil) == ToolbarTooltipPolicy.initialDelay)
        #expect(ToolbarTooltipPolicy.delay(sinceLastHidden: -0.1) == ToolbarTooltipPolicy.initialDelay)
        #expect(
            ToolbarTooltipPolicy.delay(sinceLastHidden: ToolbarTooltipPolicy.warmWindow + 0.1)
                == ToolbarTooltipPolicy.initialDelay
        )
        #expect(ToolbarTooltipPolicy.delay(sinceLastHidden: 0.2) == ToolbarTooltipPolicy.warmSwitchDelay)
    }

    @Test("ToolbarTooltipPolicy handles positive, negative-origin, flipping, and oversized tooltips")
    func tooltipPlacementPolicy() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let tipSize = CGSize(width: 140, height: 26)

        let centerAnchor = CGRect(x: 450, y: 120, width: 28, height: 26)
        let above = ToolbarTooltipPolicy.preferredFrame(tooltipSize: tipSize, anchorRect: centerAnchor, in: screen)
        #expect(above.minY > centerAnchor.maxY)
        #expect(abs(above.midX - centerAnchor.midX) < 0.01)

        let topAnchor = CGRect(x: 450, y: 566, width: 28, height: 26)
        let below = ToolbarTooltipPolicy.preferredFrame(tooltipSize: tipSize, anchorRect: topAnchor, in: screen)
        #expect(below.maxY < topAnchor.minY)
        #expect(screen.contains(below))

        let leftAnchor = CGRect(x: 4, y: 120, width: 28, height: 26)
        let clampedLeft = ToolbarTooltipPolicy.preferredFrame(tooltipSize: tipSize, anchorRect: leftAnchor, in: screen)
        #expect(clampedLeft.minX >= screen.minX + 6)

        let rightAnchor = CGRect(x: 970, y: 120, width: 28, height: 26)
        let clampedRight = ToolbarTooltipPolicy.preferredFrame(
            tooltipSize: tipSize,
            anchorRect: rightAnchor,
            in: screen
        )
        #expect(clampedRight.maxX <= screen.maxX - 6)

        // Negative-origin secondary screen left of primary display.
        let secondary = CGRect(x: -1440, y: 120, width: 1440, height: 900)
        let secondaryAnchor = CGRect(x: -1436, y: 980, width: 28, height: 26)
        let secondaryFrame = ToolbarTooltipPolicy.preferredFrame(
            tooltipSize: tipSize,
            anchorRect: secondaryAnchor,
            in: secondary
        )
        #expect(secondaryFrame.minX >= secondary.minX + 6)
        #expect(secondaryFrame.maxY < secondaryAnchor.minY)
        #expect(secondary.contains(secondaryFrame))

        // Tooltip wider than a narrow screen clamps width instead of overflowing.
        let narrow = CGRect(x: 0, y: 0, width: 100, height: 80)
        let hugeTip = CGSize(width: 300, height: 120)
        let clampedHuge = ToolbarTooltipPolicy.preferredFrame(
            tooltipSize: hugeTip,
            anchorRect: CGRect(x: 40, y: 30, width: 28, height: 26),
            in: narrow
        )
        #expect(clampedHuge.width == 88)
        #expect(clampedHuge.height == 68)
        #expect(narrow.contains(clampedHuge))
    }

    @Test("ToolbarIconLibrary provides template images for all tools and action/menu symbols")
    func allToolIconsAreAvailableTemplates() {
        for tool in AnnotationTool.allCases {
            let icon = ToolbarIconLibrary.icon(for: tool, accessibilityDescription: tool.rawValueDescription)
            #expect(icon != nil, "Missing icon for \(tool)")
            #expect(icon?.isTemplate == true, "Icon for \(tool) should be a template image")
            if tool == .text { #expect(icon?.size == NSSize(width: 16, height: 16)) }
        }
        let extraSymbols = [
            "arrow.up.and.down.square",
            "sparkles.rectangle.stack",
            "ellipsis.circle",
            "qrcode.viewfinder",
            "aspectratio",
            "arrow.left.and.right",
            "ruler",
            "arrow.uturn.backward",
            "arrow.uturn.forward",
            "text.viewfinder",
            "square.and.arrow.down",
            "pin.fill",
            "xmark",
            "checkmark"
        ]
        for symbol in extraSymbols {
            let icon = ToolbarIconLibrary.symbolImage(symbol)
            #expect(icon != nil, "Missing SF Symbol \(symbol)")
            #expect(icon?.isTemplate == true)
        }
    }

    @MainActor
    @Test("ToolbarView is compact in both capture and pinAnnotation modes")
    func compactToolbarWidth() {
        let captureToolbar = ToolbarView(frame: .zero, mode: .capture)
        captureToolbar.selectedTool = .select
        #expect(
            captureToolbar.fittingSize.width < 660,
            "fit=\(captureToolbar.fittingSize) stack=\(captureToolbar.stackView.fittingSize)"
        )
        #expect(captureToolbar.fittingSize.height < 50)

        let pinToolbar = ToolbarView(frame: .zero, mode: .pinAnnotation)
        pinToolbar.selectedTool = .select
        #expect(pinToolbar.fittingSize.width < 460)
        #expect(pinToolbar.fittingSize.height < 50)

        captureToolbar.frame.size = captureToolbar.fittingSize
        captureToolbar.layoutSubtreeIfNeeded()
        #expect(captureToolbar.confirmButton.title.isEmpty && captureToolbar.confirmButton.isProminent)
        #expect(captureToolbar.confirmButton.frame.size == CGSize(width: 32, height: 30))
        #expect(captureToolbar.optionsContainer.isHidden)
        let mainWidth = captureToolbar.stackView.fittingSize.width
        captureToolbar.selectedTool = .arrow
        #expect(!captureToolbar.optionsContainer.isHidden)
        #expect(abs(captureToolbar.stackView.fittingSize.width - mainWidth) < 0.5)
        captureToolbar.selectedTool = .select
        #expect(captureToolbar.optionsContainer.isHidden)
    }

    @MainActor
    @Test("ToolbarView syncs group memory, active highlight, status dot, and disables native system tooltip")
    func toolbarGroupStateAndStatusDot() throws {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        #expect(!toolbar.moreButton.showsStatusDot)

        toolbar.selectedAspectRatio = .sixteenNine
        #expect(toolbar.moreButton.showsStatusDot)

        toolbar.selectedAspectRatio = .free
        #expect(!toolbar.moreButton.showsStatusDot)

        toolbar.isExportStyleEnabled = true
        #expect(toolbar.moreButton.showsStatusDot)

        toolbar.selectedTool = .ellipse
        #expect(toolbar.lastToolByGroup[.shape] == .ellipse)
        let shapeButton = try #require(toolbar.groupToolButtons[.shape])
        #expect(shapeButton.isActiveHighlight)
        #expect(toolbar.directToolButtons[.select]?.isActiveHighlight == false)
        #expect(shapeButton.toolTip == nil)
        #expect(shapeButton.accessibilityLabel()?.contains(ToolbarIconLibrary.tooltip(for: .ellipse)) == true)

        toolbar.selectedTool = .arrow
        #expect(!shapeButton.isActiveHighlight)
        #expect(toolbar.lastToolByGroup[.shape] == .ellipse)
        #expect(toolbar.directToolButtons[.arrow]?.isActiveHighlight == true)
    }

    @MainActor
    @Test("ToolbarIconButton places dropdown caret at bottom-right and status dot at top-right in unflipped space")
    func badgeGeometryMatchesVisualCorners() throws {
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        parent.wantsLayer = true
        let button = ToolbarIconButton(frame: CGRect(x: 10, y: 20, width: 30, height: 26))
        button.showsDropdownIndicator = true
        button.showsStatusDot = true
        parent.addSubview(button)
        parent.layoutSubtreeIfNeeded()

        let parentLayer = try #require(parent.layer)
        let buttonLayer = try #require(button.layer)
        let pathBounds = try #require(button.dropdownLayer.path?.boundingBox)
        let caretInParent = buttonLayer.convert(pathBounds, to: parentLayer)
        let dotInParent = buttonLayer.convert(button.statusDotLayer.frame, to: parentLayer)

        // In unflipped parent (y=20 bottom, y=46 top), caret must sit lower than status dot.
        #expect(caretInParent.maxX > 34)
        #expect(caretInParent.midY < button.frame.midY)
        #expect(dotInParent.maxX > 34)
        #expect(dotInParent.midY > button.frame.midY)

        // Hit area in flipped NSButton space matches bottom-right caret and rejects top-right.
        #expect(button.isDropdownCornerHit(at: CGPoint(x: 26, y: 22)))
        #expect(!button.isDropdownCornerHit(at: CGPoint(x: 26, y: 4)))
    }

    @MainActor
    @Test("ToolbarIconButton suppresses hover when disabled and stays unscaled on hover")
    func disabledHoverAndResizeTransform() throws {
        let button = ToolbarIconButton(frame: .zero)
        var lastHoverEvent: Bool?
        button.onHoverChanged = { _, hovered in lastHoverEvent = hovered }

        button.setHoveredForTesting(true)
        #expect(button.isHovered)

        button.frame = CGRect(x: 0, y: 0, width: 30, height: 30)
        button.layout()
        let transform = try #require(button.layer?.transform)
        #expect(CATransform3DEqualToTransform(transform, CATransform3DIdentity))

        // Disabling clears active hover and notifies listeners.
        button.isEnabled = false
        #expect(!button.isHovered)
        #expect(lastHoverEvent == false)

        // Hover while disabled stays false.
        button.setHoveredForTesting(true)
        #expect(!button.isHovered)
    }

    @MainActor
    @Test("ToolbarTooltipController lifecycle honors hide mismatch, hidden ancestor, and cleanup")
    func tooltipControllerLifecycle() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 100, y: 100, width: 600, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let toolbar = ToolbarView(frame: CGRect(x: 10, y: 10, width: 680, height: 60), mode: .capture)
        let otherView = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        window.contentView?.addSubview(toolbar)
        window.contentView?.addSubview(otherView)
        window.orderFrontRegardless()

        let anchor = try #require(toolbar.directToolButtons[.select])
        let controller = toolbar.tooltipController

        toolbar.isHidden = true
        controller.scheduleShow(text: "Hidden", for: anchor)
        #expect(!controller.hasPendingShow)
        toolbar.isHidden = false

        controller.present(text: "Test Tip", for: anchor)
        #expect(controller.isVisible)
        controller.hide(for: otherView)
        #expect(controller.isVisible)

        controller.scheduleShow(text: "Pending", for: anchor)
        #expect(controller.hasPendingShow)
        toolbar.dismissTransientUI()
        #expect(!controller.hasPendingShow)
        #expect(!controller.isVisible)

        controller.present(text: "Cleanup", for: anchor)
        #expect(controller.isVisible)
        toolbar.cleanup()
        #expect(controller.panel == nil)
    }

    @MainActor
    @Test("handleSavePNG dismisses any visible tooltip before ordering out overlay windows")
    func saveFlowDismissesVisibleTooltipBeforeOrderOut() async throws {
        let image = try makeTinyToolbarTestImage()
        let manager = makeHeadlessCaptureManager()
        manager.ordersOverlayFront = true
        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 600, height: 400), image: image)
        session.selectionView.selectionRect = CGRect(x: 50, y: 50, width: 200, height: 150)
        session.selectionView.layoutToolbar()
        manager.configureAndStartSession(session)
        defer { manager.cancelActiveSession() }

        let sessionAnchor = try #require(session.selectionView.toolbarView.directToolButtons[.arrow])
        session.selectionView.toolbarView.tooltipController.present(text: "Arrow", for: sessionAnchor)
        #expect(session.selectionView.toolbarView.tooltipController.isVisible)

        var tooltipHiddenDuringSave = false
        var overlayHiddenDuringSave = false
        manager.savePNGHandler = { _ in
            tooltipHiddenDuringSave = !session.selectionView.toolbarView.tooltipController.isVisible
            overlayHiddenDuringSave = !session.overlayWindow.isVisible
            return .cancelled
        }
        manager.handleSavePNG(from: session)
        await manager.savePNGTask?.value
        #expect(tooltipHiddenDuringSave)
        #expect(overlayHiddenDuringSave)
        #expect(!session.selectionView.toolbarView.tooltipController.isVisible)
    }

    @MainActor
    @Test("aspectRatioItemClicked applies selected ratio without cycling when callback is unset")
    func aspectRatioAndGroupButtonWiring() throws {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        let menuItem = NSMenuItem(title: "16:9", action: nil, keyEquivalent: "")
        menuItem.tag = SelectionAspectRatio.allCases.firstIndex(of: .sixteenNine) ?? 3

        var selectedRatioFromCallback: SelectionAspectRatio?
        toolbar.onSelectAspectRatio = { selectedRatioFromCallback = $0 }
        toolbar.aspectRatioItemClicked(menuItem)
        #expect(toolbar.selectedAspectRatio == .sixteenNine)
        #expect(selectedRatioFromCallback == .sixteenNine)
        #expect(toolbar.moreButton.showsStatusDot)

        // Clicking an inactive non-extras group button immediately selects its remembered tool.
        toolbar.selectedTool = .select
        var selectedFromCallback: AnnotationTool?
        toolbar.onSelectTool = { selectedFromCallback = $0 }
        let shapeButton = try #require(toolbar.groupToolButtons[.shape])
        toolbar.groupButtonClicked(shapeButton)
        #expect(toolbar.selectedTool == .rectangle)
        #expect(selectedFromCallback == .rectangle)

        // Toggling export style updates moreButton status dot.
        toolbar.selectedAspectRatio = .free
        #expect(!toolbar.moreButton.showsStatusDot)
        toolbar.exportStyleClicked()
        #expect(toolbar.isExportStyleEnabled)
        #expect(toolbar.moreButton.showsStatusDot)
    }
}

private extension ToolbarUXTests {
    func makeTinyToolbarTestImage() throws -> CGImage {
        var pixels = [UInt8](repeating: 255, count: 40 * 40 * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: 40,
            height: 40,
            bitsPerComponent: 8,
            bytesPerRow: 40 * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw ToolbarTestError.failedToCreateImage
        }
        return image
    }

    enum ToolbarTestError: Error {
        case failedToCreateImage
    }

    @MainActor
    func makeHeadlessCaptureManager() -> CaptureManager {
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let board = NSPasteboard(name: NSPasteboard.Name("PinSnapTests.ToolbarUX.\(UUID().uuidString)"))
        return CaptureManager(
            permissionService: ToolbarTestPermissionStub(),
            screenCaptureService: ToolbarTestCaptureStub(),
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: pinManager
        )
    }
}

private extension AnnotationTool {
    var rawValueDescription: String {
        String(describing: self)
    }
}

@MainActor
private final class ToolbarTestPermissionStub: ScreenCapturePermissionProviding {
    var isGranted: Bool { true }
    @discardableResult
    func requestAccess() -> Bool { true }
    func openSystemSettings() -> Bool { false }
}

private actor ToolbarTestCaptureStub: ScreenCapturing {
    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        throw CancellationError()
    }
}
