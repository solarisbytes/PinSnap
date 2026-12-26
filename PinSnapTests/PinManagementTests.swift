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
            hasBakedShadow: true,
            hasBakedCornerRadius: true
        )
        manager.pinWindow(pin.window, didRotateBy: 1)
        manager.pinWindowDidFlipHorizontal(pin.window)
        manager.toggleThumbnailMode(for: pin)

        manager.replaceContent(of: pin, with: .text("Replaced"), on: screen)
        #expect(!pin.isThumbnailMode)
        #expect(pin.orientation == .identity)
        #expect(!pin.hasBakedShadow)
        #expect(!pin.hasBakedCornerRadius)
        #expect(pin.cornerRadius == manager.defaultPinCornerRadius)
        if case let .text(value) = pin.content {
            #expect(value == "Replaced")
        } else {
            Issue.record("Expected content to be text after replacement")
        }
        manager.closeAll()
    }

    @Test("Pin corner radius clamps bounds, renders rounded corners, preserves on reopen, and respects baked shadow")
    func pinCornerRadiusLifecycleAndRendering() throws {
        #expect(PinGeometry.clampedCornerRadius(-4) == 0)
        #expect(PinGeometry.clampedCornerRadius(99) == PinGeometry.maxCornerRadius)
        #expect(PinGeometry.clampedCornerRadius(.nan) == PinGeometry.defaultCornerRadius)

        let manager = makeManager()
        manager.defaultPinCornerRadius = 12
        let img = try makeTestImage(width: 80, height: 80)

        let pin = manager.addPin(image: img, frame: CGRect(x: 100, y: 100, width: 80, height: 80))
        #expect(pin.cornerRadius == 12)
        #expect(pin.window.cornerRadius == 12)

        let roundedSnapshot = try #require(pin.window.snapshotImage())
        let roundedCorner = try #require(ColorConversion.sRGBPixelColor(in: roundedSnapshot, x: 0, y: 0))
        #expect(roundedCorner.alpha < 0.01)

        #expect(manager.setCornerRadius(0, for: pin))
        #expect(pin.cornerRadius == 0)
        let sharpSnapshot = try #require(pin.window.snapshotImage())
        let sharpCorner = try #require(ColorConversion.sRGBPixelColor(in: sharpSnapshot, x: 0, y: 0))
        #expect(sharpCorner.alpha > 0.99)

        #expect(manager.setCornerRadius(16, for: pin))
        manager.closePin(pin, recordForReopen: true)
        let reopened = try #require(manager.reopenLastClosedPin())
        #expect(reopened.cornerRadius == 16)
        #expect(reopened.window.cornerRadius == 16)

        let bakedPin = manager.addPin(
            image: img,
            frame: CGRect(x: 120, y: 120, width: 80, height: 80),
            hasBakedShadow: true,
            cornerRadius: 16
        )
        #expect(bakedPin.cornerRadius == 0)
        #expect(!manager.setCornerRadius(12, for: bakedPin))
        #expect(bakedPin.cornerRadius == 0)
        manager.closeAll()
    }

    @Test("Baked corners disable only corner menu while keeping shadow enabled; rotation and thumbnail keep clipping")
    func bakedCornersMenuAndTransformClipping() throws {
        let manager = makeManager()
        let img = try makeTestImage(width: 80, height: 80)

        let bakedCornerPin = manager.addPin(
            image: img,
            frame: CGRect(x: 140, y: 140, width: 80, height: 80),
            hasBakedShadow: false,
            hasBakedCornerRadius: true,
            cornerRadius: 0
        )
        #expect(bakedCornerPin.window.hasShadow)
        #expect(!manager.setCornerRadius(12, for: bakedCornerPin))
        manager.closePin(bakedCornerPin, recordForReopen: true)
        let reopenedBakedCorner = try #require(manager.reopenLastClosedPin())
        #expect(reopenedBakedCorner.hasBakedCornerRadius)
        #expect(reopenedBakedCorner.window.hasBakedCornerRadius)
        let bakedMenu = reopenedBakedCorner.window.makeContextMenu()
        #expect(try #require(bakedMenu.item(withTitle: L10n.tr("pin.menu.shadow"))).isEnabled)
        #expect(try !#require(bakedMenu.item(withTitle: L10n.tr("pin.menu.cornerRadius.baked"))).isEnabled)

        let sharpCodePin = manager.addPin(
            image: img,
            frame: CGRect(x: 160, y: 160, width: 80, height: 80),
            hasBakedShadow: false,
            hasBakedCornerRadius: false,
            cornerRadius: 0
        )
        let sharpCornerItem = try #require(
            sharpCodePin.window.makeContextMenu().item(withTitle: L10n.tr("pin.menu.cornerRadius"))
        )
        #expect(sharpCornerItem.isEnabled)
        let noneItem = try #require(sharpCornerItem.submenu?.item(withTitle: L10n.tr("pin.menu.cornerRadius.none")))
        #expect(noneItem.state == .on)

        manager.setDefaultCornerRadius(20, applyToExisting: true)
        #expect(sharpCodePin.cornerRadius == 20)
        #expect(reopenedBakedCorner.cornerRadius == 0)

        manager.pinWindow(sharpCodePin.window, didRotateBy: 1)
        manager.pinWindowDidFlipHorizontal(sharpCodePin.window)
        let rotatedSnap = try #require(sharpCodePin.window.snapshotImage())
        #expect(try (#require(ColorConversion.sRGBPixelColor(in: rotatedSnap, x: 0, y: 0))).alpha < 0.01)

        manager.toggleThumbnailMode(for: sharpCodePin)
        #expect(sharpCodePin.isThumbnailMode)
        let thumbSnap = try #require(sharpCodePin.window.snapshotImage())
        #expect(try (#require(ColorConversion.sRGBPixelColor(in: thumbSnap, x: 0, y: 0))).alpha < 0.01)
        manager.closeAll()
    }

    @Test("ColorCardPinView and TextCardPinView render rounded and sharp snapshots cleanly")
    func colorAndTextCardPinCornerSnapshots() throws {
        let manager = makeManager()
        let colorPin = manager.addPin(
            content: .color(hex: "#336699", color: SRGBColor(red: 0.2, green: 0.4, blue: 0.6)),
            frame: CGRect(x: 100, y: 100, width: 120, height: 80),
            baseSize: CGSize(width: 120, height: 80),
            cornerRadius: 12
        )
        let colorRounded = try #require(colorPin.window.snapshotImage())
        #expect(try (#require(ColorConversion.sRGBPixelColor(in: colorRounded, x: 0, y: 0))).alpha < 0.01)
        #expect(manager.setCornerRadius(0, for: colorPin))
        let colorSharp = try #require(colorPin.window.snapshotImage())
        #expect(try (#require(ColorConversion.sRGBPixelColor(in: colorSharp, x: 0, y: 0))).alpha > 0.99)

        let textPin = manager.addPin(
            content: .text("Hello rounded pin"),
            frame: CGRect(x: 240, y: 100, width: 180, height: 60),
            baseSize: CGSize(width: 180, height: 60),
            cornerRadius: 12
        )
        #expect(textPin.window.cornerRadius == 12)
        let truncatedPayload = PinRichTextPayload(
            runs: [],
            plainText: String(repeating: "Line\n", count: 4),
            isTruncated: true
        )
        let truncatedPin = manager.addPin(
            content: .richText(truncatedPayload),
            frame: CGRect(x: 240, y: 200, width: 200, height: 80),
            baseSize: CGSize(width: 200, height: 80),
            cornerRadius: 12
        )
        #expect(manager.setCornerRadius(0, for: truncatedPin))
        #expect(truncatedPin.window.cornerRadius == 0)
        let textRounded = try #require(textPin.window.snapshotImage())
        #expect(try (#require(ColorConversion.sRGBPixelColor(in: textRounded, x: 0, y: 0))).alpha < 0.01)
        let truncatedSharp = try #require(truncatedPin.window.snapshotImage())
        // TextCardPinView uses a 0.97-alpha light paper background.
        #expect(try (#require(ColorConversion.sRGBPixelColor(in: truncatedSharp, x: 0, y: 0))).alpha > 0.95)
        manager.closeAll()
    }
}
