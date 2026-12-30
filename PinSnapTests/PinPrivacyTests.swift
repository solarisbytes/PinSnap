import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct PinPrivacyTests {
    private func makeTestImage(width: Int = 20, height: Int = 20) throws -> CGImage {
        var pixels = [UInt8](repeating: 180, count: width * height * 4)
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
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

    @Test("Privacy state stays hidden until every active condition clears")
    func privacyStateRequiresAllConditionsCleared() {
        var state = PinPrivacyState()
        #expect(!state.isHidden)

        let hidForLock = state.set(.screenLocked, active: true)
        #expect(hidForLock)
        #expect(state.isHidden)
        let changedForScreensaver = state.set(.screensaverRunning, active: true)
        #expect(!changedForScreensaver)
        #expect(state.isHidden)
        let changedForUnlock = state.set(.screenLocked, active: false)
        #expect(!changedForUnlock)
        #expect(state.isHidden)
        let restored = state.set(.screensaverRunning, active: false)
        #expect(restored)
        #expect(!state.isHidden)
        let repeatedRestore = state.set(.screensaverRunning, active: false)
        #expect(!repeatedRestore)
    }

    @Test("Privacy hide orders pins out and restores without changing the user's hidden preference")
    func privacyHideRestoresWithoutMutatingUserPreference() throws {
        let manager = PinManager()
        manager.ordersWindowsFront = true
        defer { manager.closeAll() }
        let image = try makeTestImage()

        let pin = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 20, height: 20))
        #expect(pin.window.isVisible)

        manager.hidePinsForPrivacy()
        #expect(manager.isPrivacyHidden)
        #expect(!manager.arePinsHidden)
        #expect(!pin.window.isVisible)

        manager.restorePinsAfterPrivacy()
        #expect(!manager.isPrivacyHidden)
        #expect(!manager.arePinsHidden)
        #expect(pin.window.isVisible)

        manager.hideAllPins()
        manager.hidePinsForPrivacy()
        manager.restorePinsAfterPrivacy()
        #expect(manager.arePinsHidden)
        #expect(!pin.window.isVisible)

        manager.showAllPins()
        manager.hidePinsForPrivacy()
        manager.showAllPins()
        #expect(!manager.arePinsHidden)
        #expect(manager.isPrivacyHidden)
        #expect(!pin.window.isVisible)
        manager.restorePinsAfterPrivacy()
        #expect(pin.window.isVisible)

        manager.hidePinsForPrivacy()
        let lockedPin = manager.addPin(image: image, frame: CGRect(x: 140, y: 100, width: 20, height: 20))
        #expect(!lockedPin.window.isVisible)
        manager.restorePinsAfterPrivacy()
        #expect(lockedPin.window.isVisible)
    }

    @Test("Coordinator hides on first active condition and restores only after all conditions end")
    func coordinatorTracksConditions() throws {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        defer { manager.closeAll() }
        let image = try makeTestImage()
        _ = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 20, height: 20))

        let coordinator = PinPrivacyCoordinator(pinManager: manager)
        coordinator.note(.sessionInactive, active: true)
        #expect(manager.isPrivacyHidden)
        coordinator.note(.screenLocked, active: true)
        #expect(manager.isPrivacyHidden)
        coordinator.note(.sessionInactive, active: false)
        #expect(manager.isPrivacyHidden)
        coordinator.note(.screenLocked, active: false)
        #expect(!manager.isPrivacyHidden)
    }
}
