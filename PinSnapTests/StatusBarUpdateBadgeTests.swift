import AppKit
@testable import PinSnap
import Testing

@MainActor
struct StatusBarUpdateBadgeTests {
    @Test("版本标签规范化去除多余 v 前缀与空白，空串回退到 v0.0.0")
    func normalizedVersionLabelHandlesPrefixesAndEmptyInput() {
        #expect(StatusBarController.normalizedVersionLabel("0.1.1") == "v0.1.1")
        #expect(StatusBarController.normalizedVersionLabel("v0.2.0") == "v0.2.0")
        #expect(StatusBarController.normalizedVersionLabel(" VV1.0.0-beta.1 ") == "v1.0.0-beta.1")
        #expect(StatusBarController.normalizedVersionLabel("   ") == "v0.0.0")
    }

    @Test("菜单版本行、更新入口文案、toolTip 与无障碍描述在有无更新时格式正确")
    func menuTitlesAndTooltipsReflectUpdateState() {
        #expect(
            StatusBarController.versionMenuTitle(currentVersion: "0.1.1", availableUpdateVersion: nil)
                == "当前版本：v0.1.1"
        )
        #expect(
            StatusBarController.versionMenuTitle(currentVersion: "0.1.1", availableUpdateVersion: "v0.2.0")
                == "当前版本：v0.1.1（可更新至 v0.2.0）"
        )
        #expect(
            StatusBarController.updateAvailableMenuTitle(version: "0.2.0")
                == "发现新版本 v0.2.0，下载更新…"
        )
        #expect(
            StatusBarController.statusToolTip(currentVersion: "0.1.1", availableUpdateVersion: nil)
                == "PinSnap v0.1.1 — 截图贴图"
        )
        #expect(
            StatusBarController.statusToolTip(currentVersion: "0.1.1", availableUpdateVersion: "0.2.0")
                == "PinSnap v0.1.1 — 发现新版本 v0.2.0，点击查看更新"
        )
        #expect(
            StatusBarController.statusAccessibilityDescription(availableUpdateVersion: nil)
                == "PinSnap"
        )
        #expect(
            StatusBarController.statusAccessibilityDescription(availableUpdateVersion: "v0.2.0")
                == "PinSnap，发现新版本 v0.2.0"
        )
    }

    @Test("菜单红点与托盘角标图在深/浅色与 1x/2x 下渲染正确并保留透明抠空")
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

        // 深色模式 2x：底图偏白、右上角红点、抠空环保持透明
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
        // 抠空环位于距中心 (15, 15) pt 半径 2.5~3.5pt 之间；(15, 12) pt → 像素 (30, 12) 正落环内
        let cutoutPixel = try #require(darkBitmap.colorAt(x: 30, y: 12)?.usingColorSpace(.sRGB))
        #expect(cutoutPixel.alphaComponent < 0.1)

        // 浅色模式 2x：底图偏黑、右上角红点仍为红色
        let lightBadged = StatusBarController.makeBadgedStatusIcon(baseImage: base, isDarkAppearance: false)
        let lightBitmap = try rasterize(lightBadged, pixelSize: 36)
        let lightGlyph = try #require(lightBitmap.colorAt(x: 10, y: 26)?.usingColorSpace(.sRGB))
        #expect(lightGlyph.redComponent < 0.2 && lightGlyph.greenComponent < 0.2 && lightGlyph.blueComponent < 0.2)
        let lightBadge = try #require(lightBitmap.colorAt(x: 30, y: 6)?.usingColorSpace(.sRGB))
        #expect(lightBadge.redComponent > 0.7 && lightBadge.redComponent > lightBadge.greenComponent + 0.3)

        // 1x 栅格化验证
        let oneXBitmap = try rasterize(lightBadged, pixelSize: 18)
        let oneXBadge = try #require(oneXBitmap.colorAt(x: 15, y: 3)?.usingColorSpace(.sRGB))
        #expect(oneXBadge.redComponent > 0.7 && oneXBadge.alphaComponent > 0.8)
    }

    @Test("状态栏角标状态与外观缓存切换正确")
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
        #expect(controller.statusItem.button?.image?.accessibilityDescription == "PinSnap，发现新版本 v0.2.0")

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
