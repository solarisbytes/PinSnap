import AppKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct WhiteboardPinTests {
    @Test("Whiteboard preferences normalize invalid HEX and out-of-range sizes and support persistence")
    func whiteboardPreferencesNormalizationAndPersistence() throws {
        let suite = "PinSnapTests.Whiteboard.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let bad = WhiteboardPreferences.normalized(backgroundColorHex: "not-a-color", width: 50, height: 9999)
        #expect(bad.backgroundColorHex == WhiteboardPreferences.defaultBackgroundHex)
        #expect(bad.defaultWidth == WhiteboardPreferences.minWidth)
        #expect(bad.defaultHeight == WhiteboardPreferences.maxHeight)

        let store = WhiteboardPreferencesStore(defaults: defaults)
        let custom = WhiteboardPreferences(backgroundColorHex: "#1F2937", defaultWidth: 800, defaultHeight: 500)
        store.save(custom)
        #expect(store.load() == custom)
    }

    @Test(
        "Whiteboard pin creation enters re-annotation automatically; supports canvas clear and close restore"
    )
    func whiteboardLifecycleAnnotateClearAndReopen() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let manager = PinManager()
        manager.ordersWindowsFront = false

        let prefs = WhiteboardPreferences(backgroundColorHex: "#1F2937", defaultWidth: 400, defaultHeight: 300)
        let pin = try #require(manager.addWhiteboardPin(preferences: prefs, on: screen, autoStartAnnotation: true))
        #expect(pin.isWhiteboard)
        #expect(pin.window.isWhiteboard)
        #expect(manager.activeAnnotationSession?.item.id == pin.id)

        // Add an annotation stroke, confirm, then clear
        let session = try #require(manager.activeAnnotationSession)
        session.canvasView.history.append(AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 0, y: 0, width: 400, height: 300)),
            color: .red,
            isFilled: true
        ))
        session.confirm()
        #expect(manager.activeAnnotationSession == nil)

        #expect(manager.clearWhiteboard(for: pin))
        if case let .image(blank) = pin.content {
            let bytes = try #require(blank.dataProvider?.data as Data?)
            // #1F2937 -> R=31, G=41, B=55
            #expect(bytes[0] < 50 && bytes[2] > bytes[0])
        } else {
            Issue.record("Whiteboard should still be image content after clearing")
        }

        manager.closePin(pin, recordForReopen: true)
        let reopened = try #require(manager.reopenLastClosedPin())
        #expect(reopened.isWhiteboard)
        #expect(reopened.window.isWhiteboard)
        manager.closeAll()
    }

    @Test(
        "Oversized whiteboards fit visible screen; clearing after rotate/scale restores unstretched aspect ratio"
    )
    func oversizedAndRotatedWhiteboardClearGeometry() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let manager = PinManager()
        manager.ordersWindowsFront = false

        let huge = WhiteboardPreferences(backgroundColorHex: "#FFFFFF", defaultWidth: 2400, defaultHeight: 1600)
        let bigPin = try #require(manager.addWhiteboardPin(preferences: huge, on: screen, autoStartAnnotation: false))
        #expect(bigPin.window.frame.width <= screen.visibleFrame.width * 0.86)
        #expect(bigPin.window.frame.height <= screen.visibleFrame.height * 0.86)
        #expect(bigPin.scale < 1.0)

        let prefs = WhiteboardPreferences(backgroundColorHex: "#FFFFFF", defaultWidth: 400, defaultHeight: 300)
        let pin = try #require(manager.addWhiteboardPin(preferences: prefs, on: screen, autoStartAnnotation: false))
        pin.scale = 1.5
        pin.orientation = pin.orientation.rotated(by: 1)
        pin.window.orientation = pin.orientation
        pin.window.setFrame(CGRect(x: 100, y: 100, width: 450, height: 600), display: true)

        #expect(manager.clearWhiteboard(for: pin))
        let ratio = pin.window.frame.width / pin.window.frame.height
        #expect(abs(ratio - 400.0 / 300.0) < 0.001)
        #expect(abs(pin.window.frame.width - 600) < 0.5)
        #expect(abs(pin.window.frame.height - 450) < 0.5)
        manager.closeAll()
    }
}
