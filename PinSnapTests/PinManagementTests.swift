import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct PinManagementTests {
    private func makeTestImage(width: Int = 80, height: Int = 40, red: UInt8 = 200) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            pixels[idx] = red
            pixels[idx + 1] = 100
            pixels[idx + 2] = 50
            pixels[idx + 3] = 255
        }
        let ctx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    private func makeManager() -> PinManager {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        return manager
    }

    @Test("Hiding and showing all pins preserves position, scale, rotation, flip, opacity, and click-through count")
    func hideAndShowPreservesAllPinState() throws {
        let manager = makeManager()
        let img = try makeTestImage()
        let pin = manager.addPin(image: img, frame: CGRect(x: 120, y: 140, width: 120, height: 60))
        manager.pinWindow(pin.window, didChangeOpacity: 0.6)
        manager.pinWindow(pin.window, didRotateBy: 1)
        manager.pinWindowDidFlipHorizontal(pin.window)
        manager.pinWindow(pin.window, didToggleMouseTransparent: true)
        let beforeFrame = pin.window.frame

        #expect(manager.mouseTransparentCount == 1)
        #expect(manager.toggleAllPinsVisibility())
        #expect(manager.arePinsHidden)
        #expect(manager.mouseTransparentCount == 1)

        #expect(!manager.toggleAllPinsVisibility())
        #expect(!manager.arePinsHidden)
        #expect(pin.window.frame == beforeFrame)
        #expect(pin.opacity == 0.6)
        #expect(pin.orientation.quarterTurns == 1)
        #expect(pin.orientation.isFlippedHorizontal)
        #expect(manager.mouseTransparentCount == 1)
        manager.closeAll()
    }

    @Test("Thumbnail mode round-trip restores original size and ratio, and hasBakedShadow prevents double shadows")
    func thumbnailRoundTripAndBakedShadowGuard() throws {
        let manager = makeManager()
        let img = try makeTestImage(width: 200, height: 100)
        let regularPin = manager.addPin(
            image: img,
            frame: CGRect(x: 100, y: 100, width: 200, height: 100),
            hasBakedShadow: false
        )
        let originalFrame = regularPin.window.frame
        regularPin.scale = 1.5
        regularPin.window.currentScale = 1.5

        manager.toggleThumbnailMode(for: regularPin)
        #expect(regularPin.isThumbnailMode)
        #expect(max(regularPin.window.frame.width, regularPin.window.frame.height) <= PinGeometry.thumbnailMaxDimension)

        manager.toggleThumbnailMode(for: regularPin)
        #expect(!regularPin.isThumbnailMode)
        #expect(regularPin.window.frame == originalFrame)
        #expect(regularPin.scale == 1.5)

        let bakedPin = manager.addPin(
            image: img,
            frame: CGRect(x: 150, y: 150, width: 120, height: 60),
            hasBakedShadow: true
        )
        #expect(!bakedPin.window.hasShadow)
        #expect(!manager.toggleShadow(for: bakedPin))
        #expect(!bakedPin.window.hasShadow)

        #expect(manager.toggleShadow(for: regularPin))
        #expect(!regularPin.isShadowEnabled)
        #expect(!regularPin.window.hasShadow)
        #expect(manager.toggleShadow(for: regularPin))
        #expect(regularPin.isShadowEnabled)
        #expect(regularPin.window.hasShadow)
        manager.closeAll()
    }

    @Test("Closing and destroying are clearly distinct; the history stack evicts by count limit and supports restore")
    func closeVsDestroyAndReopenHistory() throws {
        let manager = makeManager()
        let img = try makeTestImage(width: 20, height: 20)
        for index in 0 ..< (PinManager.maxClosedHistoryCount + 3) {
            let pin = manager.addPin(image: img, frame: CGRect(x: 100 + index, y: 100, width: 20, height: 20))
            manager.closePin(pin, recordForReopen: true)
        }
        #expect(manager.closedPinHistory.count == PinManager.maxClosedHistoryCount)
        #expect(manager.canReopenLastClosedPin)

        let destroyed = manager.addPin(image: img, frame: CGRect(x: 300, y: 300, width: 20, height: 20))
        let countBeforeDestroy = manager.closedPinHistory.count
        manager.destroyPin(destroyed)
        #expect(manager.closedPinHistory.count == countBeforeDestroy)

        let reopened = try #require(manager.reopenLastClosedPin())
        #expect(manager.items.contains { $0.id == reopened.id })

        manager.clearClosedHistory()
        #expect(!manager.canReopenLastClosedPin)
        manager.closeAll()
    }

    @Test("replaceContent replaces pin content and resets orientation/thumbnail/bakedShadow")
    func replaceContentResetsTransientState() throws {
        let manager = makeManager()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        let imgA = try makeTestImage(width: 100, height: 50, red: 255)
        let pin = manager.addPin(
            image: imgA,
            frame: CGRect(x: 200, y: 200, width: 100, height: 50),
            hasBakedShadow: true
        )
        manager.pinWindow(pin.window, didRotateBy: 1)
        manager.pinWindowDidFlipHorizontal(pin.window)
        manager.toggleThumbnailMode(for: pin)

        manager.replaceContent(of: pin, with: .text("Replaced"), on: screen)
        #expect(!pin.isThumbnailMode)
        #expect(pin.orientation == .identity)
        #expect(!pin.hasBakedShadow)
        if case let .text(value) = pin.content {
            #expect(value == "Replaced")
        } else {
            Issue.record("Expected content to be text after replacement")
        }
        manager.closeAll()
    }
}
