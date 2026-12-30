import AppKit
import CoreGraphics
@testable import PinSnap
import Testing

@MainActor
struct ComponentSupportTests {
    @Test("Recording HUD placement reuses shared placement and keeps bottom-edge overflow fallback")
    func recordingHUDFallback() {
        let size = CGSize(width: 236, height: 44)
        let tinyScreen = CGRect(x: -800, y: 100, width: 300, height: 120)
        let clamped = RecordingHUDPlacement.hudFrame(
            size: size,
            regionGlobalRect: CGRect(x: -700, y: 110, width: 280, height: 100),
            visibleFrame: tinyScreen
        )
        #expect(tinyScreen.contains(clamped))
        #expect(clamped.minY == tinyScreen.minY + 8)
    }

    @Test("Inline bars reuse FloatingPlacement above/below and clamp within host bounds")
    func inlineBarPlacement() throws {
        let image = try #require(makeTestBitmap())
        let view = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        defer { view.cleanup() }
        let bar = NSView(frame: CGRect(x: 0, y: 0, width: 80, height: 30))

        let selection = CGRect(x: 60, y: 100, width: 80, height: 40)
        view.placeInlineBarNearSelection(bar, near: selection)
        #expect(abs(bar.frame.midX - selection.midX) < 0.01)
        #expect(bar.frame.minY >= selection.maxY + 8 - 0.01)
        #expect(view.bounds.contains(bar.frame))

        let topSelection = CGRect(x: 60, y: 160, width: 80, height: 30)
        view.placeInlineBarNearSelection(bar, near: topSelection)
        #expect(bar.frame.maxY <= topSelection.minY - 8 + 0.01)
        #expect(view.bounds.contains(bar.frame))
    }

    @Test("UtilityWindowSupport configures utility window and floating panel chrome")
    func utilityWindowSupportChrome() {
        let window = UtilityWindowSupport.makeWindow(
            title: "Test Window",
            size: CGSize(width: 320, height: 240)
        )
        #expect(window.title == "Test Window")
        #expect(!window.isReleasedWhenClosed)
        #expect(window.styleMask.contains(.titled))
        #expect(window.styleMask.contains(.closable))

        let panel = UtilityWindowSupport.makeFloatingPanel(
            title: "Test Panel",
            size: CGSize(width: 200, height: 100)
        )
        #expect(panel.title == "Test Panel")
        #expect(!panel.isReleasedWhenClosed)
        #expect(panel.level == .floating)
        #expect(panel.styleMask == [.titled])
    }

    @Test("UIComponentFactory popup configuration stores raw values and supports fallback selection")
    func popupConfiguration() {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        UIComponentFactory.configurePopup(
            popup,
            options: [("Alpha", "a"), ("Beta", "b")],
            target: nil,
            action: nil,
            controlSize: nil
        )
        #expect(popup.itemTitles == ["Alpha", "Beta"])
        #expect(popup.selectedItem?.representedObject as? String == "a")

        UIComponentFactory.selectPopupItem(popup, rawValue: "b")
        #expect(popup.selectedItem?.representedObject as? String == "b")

        UIComponentFactory.selectPopupItem(popup, rawValue: "missing", fallbackFirst: true)
        #expect(popup.selectedItem?.representedObject as? String == "a")
    }

    private func makeTestBitmap() -> CGImage? {
        let context = CGContext(
            data: nil,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 200 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        return context?.makeImage()
    }
}
