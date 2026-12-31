import AppKit
@testable import PinSnap
import Testing
import XCTest

@MainActor
struct ToolbarEdgeCaseTests {
    @Test("Oversized options with custom palettes stay clamped inside narrow or negative-origin bounds")
    func narrowBoundsClampToolbarAndKeepConfirmInside() {
        let toolbar = ToolbarView(frame: .zero, mode: .capture)
        toolbar.customPalette = [
            SRGBColor(red: 0.1, green: 0.2, blue: 0.3),
            SRGBColor(red: 0.2, green: 0.3, blue: 0.4),
            SRGBColor(red: 0.3, green: 0.4, blue: 0.5),
            SRGBColor(red: 0.4, green: 0.5, blue: 0.6),
            SRGBColor(red: 0.5, green: 0.6, blue: 0.7)
        ]
        toolbar.rebuildColorSwatches()
        let host = NSView(frame: CGRect(x: -200, y: 100, width: 650, height: 500))
        host.addSubview(toolbar)
        let bounds = host.frame

        for tool in [AnnotationTool.arrow, .rectangle, .text, .magnifier] {
            toolbar.selectedTool = tool
            let naturalSize = toolbar.fittingSize
            #expect(naturalSize.width > 638, "Counterexample needs an oversized option capsule, got \(naturalSize)")
            let selection = CGRect(x: 380, y: 180, width: 60, height: 80)
            let frame = ToolbarView.preferredFrame(
                toolbarSize: naturalSize,
                forSelection: selection,
                in: bounds
            )
            #expect(bounds.contains(frame), "Frame \(frame) must stay inside \(bounds) for \(tool)")
            toolbar.frame = frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            toolbar.layoutSubtreeIfNeeded()
            let confirmInHost = toolbar.confirmButton.convert(toolbar.confirmButton.bounds, to: host)
            #expect(toolbar.frame.contains(confirmInHost), "Confirm must remain inside the toolbar frame")
        }
    }

    @Test("Compressed option segment drawing frames match actual native click targets")
    func compressedSegmentDrawingAndClickTargetsAlign() throws {
        let (window, control) = makeCompressedSegmentFixture()
        defer { window.close() }
        #expect(control.frame.width == 60)

        for index in 0 ..< 3 {
            let rect = control.segmentFrame(for: index)
            #expect(
                rect.minX >= 0 && rect.maxX <= control.bounds.maxX && rect.width > 0,
                "Segment \(index) frame \(rect) overflows \(control.bounds)"
            )
        }

        for index in 0 ..< 3 {
            let expectation = XCTestExpectation(description: "Segment \(index) action")
            let target = SegmentActionTarget { expectation.fulfill() }
            control.target = target
            control.action = #selector(SegmentActionTarget.changed(_:))
            let targetRect = control.segmentFrame(for: index)
            try ToolbarTestSupport.postClick(
                at: NSPoint(x: targetRect.midX, y: targetRect.midY),
                in: control,
                window: window
            )
            let result = withExtendedLifetime(target) {
                XCTWaiter.wait(for: [expectation], timeout: 0.5)
            }
            #expect(result == .completed)
            #expect(control.selectedSegment == index)
        }
    }

    @Test("Standalone pin annotation panel routes mouse clicks to its toolbar buttons")
    func pinAnnotationToolbarPanelRoutesClicks() throws {
        let hostVisible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = PinAnnotationToolbarPanel()
        let toolbar = panel.toolbarView
        toolbar.selectedTool = .arrow
        panel.orderFrontRegardless()
        toolbar.presentSubToolbar(.tool(.arrow), toggle: false)
        defer { panel.close() }
        panel.reposition(
            aroundPinFrame: CGRect(x: hostVisible.midX - 100, y: hostVisible.midY, width: 200, height: 160),
            in: hostVisible
        )
        panel.layoutIfNeeded()
        panel.toolbarView.layoutSubtreeIfNeeded()

        let lineWidth = XCTestExpectation(description: "Pin toolbar line width")
        let originalWidthHandler = toolbar.onSelectLineWidth
        toolbar.onSelectLineWidth = { value in
            originalWidthHandler?(value)
            lineWidth.fulfill()
        }
        let lastSegment = toolbar.widthSegment.segmentFrame(for: 2)
        let subToolbarWindow = try #require(toolbar.widthSegment.window)
        try ToolbarTestSupport.postClick(
            at: NSPoint(x: lastSegment.midX, y: lastSegment.midY),
            in: toolbar.widthSegment,
            window: subToolbarWindow
        )
        #expect(XCTWaiter.wait(for: [lineWidth], timeout: 1) == .completed)
        #expect(toolbar.selectedLineWidth == 7)

        let confirm = XCTestExpectation(description: "Pin toolbar confirm")
        panel.toolbarView.onConfirmCopy = { confirm.fulfill() }
        try ToolbarTestSupport.postClick(
            at: NSPoint(x: panel.toolbarView.confirmButton.bounds.midX, y: panel.toolbarView.confirmButton.bounds.midY),
            in: panel.toolbarView.confirmButton,
            window: panel
        )
        #expect(XCTWaiter.wait(for: [confirm], timeout: 1) == .completed)
        #expect(toolbar.presentedSubToolbar == nil)

        let narrowVisible = CGRect(x: -500, y: 100, width: 650, height: 500)
        panel.reposition(
            aroundPinFrame: CGRect(x: -60, y: 220, width: 100, height: 80),
            in: narrowVisible
        )
        panel.layoutIfNeeded()
        toolbar.layoutSubtreeIfNeeded()
        #expect(narrowVisible.contains(panel.frame), "Pin toolbar panel \(panel.frame) must fit \(narrowVisible)")
        let confirmRect = toolbar.confirmButton.convert(toolbar.confirmButton.bounds, to: toolbar)
        #expect(
            toolbar.bounds.contains(confirmRect),
            "Clamped pin toolbar must keep confirm reachable, got \(confirmRect) in \(toolbar.bounds)"
        )
    }

    private func makeCompressedSegmentFixture() -> (NSWindow, ToolbarOptionSegmentedControl) {
        let control = ToolbarOptionSegmentedControl()
        control.segmentCount = 3
        for index in 0 ..< 3 { control.setWidth(28, forSegment: index) }
        control.refreshLayout()

        let hostVisible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let window = NSWindow(
            contentRect: NSRect(
                origin: CGPoint(x: hostVisible.minX + 40, y: hostVisible.minY + 40),
                size: CGSize(width: 300, height: 160)
            ),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = .floating
        window.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(x: 40, y: 50, width: 60, height: 30))
        window.contentView?.addSubview(host)
        host.addSubview(control)
        control.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            control.topAnchor.constraint(equalTo: host.topAnchor),
            control.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        window.orderFrontRegardless()
        window.displayIfNeeded()
        host.layoutSubtreeIfNeeded()
        #expect(control.frame.width == 60)

        return (window, control)
    }
}

@MainActor
private final class SegmentActionTarget: NSObject {
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    @objc
    func changed(_: NSSegmentedControl) {
        onChange()
    }
}
