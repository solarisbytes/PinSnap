import AppKit
@testable import PinSnap
import Testing

@MainActor
struct StatusBarUpdateBadgeTests {
    @Test("Version label normalization strips extra v prefixes and whitespace and falls back to v0.0.0 for empty input")
    func normalizedVersionLabelHandlesPrefixesAndEmptyInput() {
        #expect(StatusBarController.normalizedVersionLabel("0.1.1") == "v0.1.1")
        #expect(StatusBarController.normalizedVersionLabel("v0.2.0") == "v0.2.0")
        #expect(StatusBarController.normalizedVersionLabel(" VV1.0.0-beta.1 ") == "v1.0.0-beta.1")
        #expect(StatusBarController.normalizedVersionLabel("   ") == "v0.0.0")
    }

    @Test(
        "Menu version line, update entry, toolTip, and accessibility description format with and without updates"
    )
    func menuTitlesAndTooltipsReflectUpdateState() {
        #expect(
            StatusBarController.versionMenuTitle(currentVersion: "0.1.1", availableUpdateVersion: nil)
                == L10n.format("status.version.current", "v0.1.1")
        )
        #expect(
            StatusBarController.versionMenuTitle(currentVersion: "0.1.1", availableUpdateVersion: "v0.2.0")
                == L10n.format("status.version.currentWithUpdate", "v0.1.1", "v0.2.0")
        )
        #expect(
            StatusBarController.updateAvailableMenuTitle(version: "0.2.0")
                == L10n.format("status.updateAvailableTitle", "v0.2.0")
        )
        #expect(
            StatusBarController.statusToolTip(currentVersion: "0.1.1", availableUpdateVersion: nil)
                == L10n.format("app.tooltip.base", "v0.1.1")
        )
        #expect(
            StatusBarController.statusToolTip(currentVersion: "0.1.1", availableUpdateVersion: "0.2.0")
                == L10n.format("app.tooltip.update", "v0.1.1", "v0.2.0")
        )
        #expect(
            StatusBarController.statusAccessibilityDescription(availableUpdateVersion: nil)
                == "PinSnap"
        )
        #expect(
            StatusBarController.statusAccessibilityDescription(availableUpdateVersion: "v0.2.0")
                == L10n.format("status.updateAccessibility", "v0.2.0")
        )
    }

    @Test("Menu red dot and tray badge icons render correctly in dark/light and 1x/2x and preserve transparent cutouts")
    func redDotAndBadgedIconRenderCorrectlyAcrossAppearancesAndScales() throws {
        let dot = StatusBarController.makeRedDotImage(diameter: 6)
        #expect(!dot.isTemplate)
        #expect(dot.size == NSSize(width: 6, height: 6))
        for pixelSize in [6, 12] {
            let dotBitmap = try rasterize(dot, pixelSize: pixelSize)
            let center = pixelSize / 2
            let centerColor = try #require(dotBitmap.colorAt(x: center, y: center)?.usingColorSpace(.sRGB))
            #expect(centerColor.redComponent > 0.7)
            #expect(centerColor.redComponent > centerColor.greenComponent + 0.3)
            #expect(centerColor.alphaComponent > 0.9)
        }

        let base = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(rect: rect.insetBy(dx: 3, dy: 3)).fill()
            return true
        }
        base.isTemplate = true

        // Dark mode 2x: light glyph, red dot at top-right, cutout ring stays transparent
        let darkBadged = StatusBarController.makeBadgedStatusIcon(baseImage: base, isDarkAppearance: true)
        #expect(!darkBadged.isTemplate)
        #expect(darkBadged.size == base.size)
        let darkBitmap = try rasterize(darkBadged, pixelSize: 36)
        let darkGlyph = try #require(darkBitmap.colorAt(x: 10, y: 26)?.usingColorSpace(.sRGB))
        #expect(darkGlyph.redComponent > 0.8 && darkGlyph.greenComponent > 0.8 && darkGlyph.blueComponent > 0.8)
        let badgeColor = try #require(darkBitmap.colorAt(x: 30, y: 6)?.usingColorSpace(.sRGB))
        #expect(badgeColor.redComponent > 0.7)
        #expect(badgeColor.redComponent > badgeColor.greenComponent + 0.3)
        #expect(badgeColor.alphaComponent > 0.9)
        // The cutout ring is 2.5-3.5pt from center (15, 15) pt; (15, 12) pt -> pixel (30, 12) falls inside the ring
        let cutoutPixel = try #require(darkBitmap.colorAt(x: 30, y: 12)?.usingColorSpace(.sRGB))
        #expect(cutoutPixel.alphaComponent < 0.1)

        // Light mode 2x: dark glyph, red dot at top-right stays red
        let lightBadged = StatusBarController.makeBadgedStatusIcon(baseImage: base, isDarkAppearance: false)
        let lightBitmap = try rasterize(lightBadged, pixelSize: 36)
        let lightGlyph = try #require(lightBitmap.colorAt(x: 10, y: 26)?.usingColorSpace(.sRGB))
        #expect(lightGlyph.redComponent < 0.2 && lightGlyph.greenComponent < 0.2 && lightGlyph.blueComponent < 0.2)
        let lightBadge = try #require(lightBitmap.colorAt(x: 30, y: 6)?.usingColorSpace(.sRGB))
        #expect(lightBadge.redComponent > 0.7 && lightBadge.redComponent > lightBadge.greenComponent + 0.3)

        // 1x rasterization check
        let oneXBitmap = try rasterize(lightBadged, pixelSize: 18)
        let oneXBadge = try #require(oneXBitmap.colorAt(x: 15, y: 3)?.usingColorSpace(.sRGB))
        #expect(oneXBadge.redComponent > 0.7 && oneXBadge.alphaComponent > 0.8)
    }

    @Test("Status bar badge state and appearance cache switch correctly")
    func statusButtonAppearanceUpdatesAndCachesState() {
        let controller = StatusBarController()
        let baseIcon = controller.baseStatusIcon

        controller.updateStatusButtonAppearance(availableUpdateVersion: nil, forceRedraw: true)
        #expect(controller.lastHasUpdateBadge == false)
        #expect(controller.statusItem.button?.image === baseIcon)
        #expect(controller.statusItem.button?.image?.accessibilityDescription == "PinSnap")

        controller.updateStatusButtonAppearance(availableUpdateVersion: "0.2.0")
        #expect(controller.lastHasUpdateBadge == true)
        #expect(controller.statusItem.button?.image !== baseIcon)
        #expect(controller.statusItem.button?.image?.isTemplate == false)
        #expect(controller.statusItem.button?.image?.accessibilityDescription == L10n.format(
            "status.updateAccessibility",
            "v0.2.0"
        ))

        controller.updateStatusButtonAppearance(availableUpdateVersion: nil)
        #expect(controller.lastHasUpdateBadge == false)
        #expect(controller.statusItem.button?.image === baseIcon)
    }

    private func rasterize(_ image: NSImage, pixelSize: Int) throws -> NSBitmapImageRep {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelSize,
                pixelsHigh: pixelSize,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size))
        return bitmap
    }
}
