import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct PinManagerTests {
    private func makeTestImage(width: Int = 40, height: Int = 40) throws -> CGImage {
        var pixels = [UInt8](repeating: 200, count: width * height * 4)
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

    @Test("restoreAllMouseEvents 只计数实际恢复的贴图且幂等，closeAll 清空全部贴图")
    func restoreMouseEventsCountAndCloseAll() throws {
        let manager = PinManager()
        let image = try makeTestImage()

        let pinA = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 40, height: 40))
        let pinB = manager.addPin(image: image, frame: CGRect(x: 200, y: 100, width: 40, height: 40))
        pinA.window.ignoresMouseEvents = true
        pinA.isMouseTransparent = true

        #expect(manager.items.count == 2)
        #expect(manager.restoreAllMouseEvents() == 1)
        #expect(!pinA.window.ignoresMouseEvents)
        #expect(!pinA.isMouseTransparent)
        #expect(!pinB.window.ignoresMouseEvents)
        #expect(manager.restoreAllMouseEvents() == 0)

        manager.closeAll()
        #expect(manager.items.isEmpty)
    }

    @Test("非图像贴图忽略旋转，图像贴图旋转 4 次恢复原状")
    func rotationOnlyAppliesToImagePins() throws {
        let manager = PinManager()
        let image = try makeTestImage(width: 60, height: 30)
        let imagePin = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 60, height: 30))
        let colorPin = manager.addPin(
            content: .color(hex: "#FF0000", color: .red),
            frame: CGRect(x: 200, y: 100, width: 240, height: 160),
            baseSize: CGSize(width: 240, height: 160)
        )

        manager.pinWindow(colorPin.window, didRotateBy: 1)
        #expect(colorPin.rotationQuarterTurns == 0)
        #expect(colorPin.window.frame.size == CGSize(width: 240, height: 160))

        manager.pinWindow(imagePin.window, didRotateBy: 1)
        #expect(imagePin.rotationQuarterTurns == 1)
        #expect(imagePin.window.frame.size == CGSize(width: 30, height: 60))
        manager.pinWindow(imagePin.window, didRotateBy: 3)
        #expect(imagePin.rotationQuarterTurns == 0)
        #expect(imagePin.window.frame.size == CGSize(width: 60, height: 30))

        manager.closeAll()
    }

    @Test("PasteboardService 隔离剪贴板优先级与无效写入保护")
    func pasteboardPriorityAndValidation() {
        let name = NSPasteboard.Name("io.github.solarisbytes.PinSnap.test.\(UUID().uuidString)")
        let board = NSPasteboard(name: name)
        defer { board.releaseGlobally() }

        let service = PasteboardService(pasteboard: board)
        #expect(service.readPinPayload() == nil)
        #expect(service.writeString("hello"))
        #expect(!service.writeString(""))
        if case let .text(value) = service.readPinPayload() {
            #expect(value == "hello")
        } else {
            Issue.record("空字符串写入不应破坏原有剪贴板")
        }

        #expect(service.writeString("#00FF00"))
        if case let .color(hex, _) = service.readPinPayload() {
            #expect(hex == "#00FF00")
        } else {
            Issue.record("期望解析为颜色载荷")
        }

        // 纯空白文本返回 nil
        #expect(service.writeString("   \n\t  "))
        #expect(service.readPinPayload() == nil)

        // 图像优先级高于颜色/文本
        let image = CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage()
        if let image {
            board.clearContents()
            board.setString("#FF0000", forType: .string)
            let rep = NSBitmapImageRep(cgImage: image)
            if let png = rep.representation(using: .png, properties: [:]) {
                board.setData(png, forType: .png)
            }
            if case .image = service.readPinPayload() {
                // ok
            } else {
                Issue.record("图像与颜色文本共存时应优先解析为图像载荷")
            }
        }
    }

    @Test("贴图透明度限制、穿透通知与旋转后缩放行为正确")
    func pinOpacityMouseThroughAndRotatedZoom() throws {
        let manager = PinManager()
        var toggleCount = 0
        manager.onMouseThroughChanged = { toggleCount += 1 }
        let image = try makeTestImage(width: 60, height: 30)
        let pin = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 60, height: 30))

        manager.pinWindow(pin.window, didChangeOpacity: 0.01)
        #expect(pin.opacity == PinGeometry.minOpacity)
        #expect(pin.window.alphaValue == PinGeometry.minOpacity)

        manager.pinWindow(pin.window, didToggleMouseTransparent: true)
        #expect(manager.mouseTransparentCount == 1)
        #expect(toggleCount == 1)

        manager.pinWindow(pin.window, didRotateBy: 1)
        #expect(pin.window.frame.size == CGSize(width: 30, height: 60))
        manager.pinWindow(
            pin.window,
            didZoomToScale: 2.0,
            anchorInGlobal: CGPoint(x: pin.window.frame.midX, y: pin.window.frame.midY)
        )
        #expect(pin.scale == 2.0)
        #expect(pin.window.frame.size == CGSize(width: 60, height: 120))

        manager.closeAll()
    }

    @Test("贴图实际命中视图接受首次鼠标事件，避免非焦点状态下首次拖动失效")
    func pinContentViewAcceptsFirstMouse() throws {
        let manager = PinManager()
        let image = try makeTestImage()

        let imagePin = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 40, height: 40))
        let colorPin = manager.addPin(
            content: .color(hex: "#FF0000", color: .red),
            frame: CGRect(x: 200, y: 100, width: 240, height: 160),
            baseSize: CGSize(width: 240, height: 160)
        )
        let textPin = manager.addPin(
            content: .text("Hello"),
            frame: CGRect(x: 300, y: 100, width: 200, height: 80),
            baseSize: CGSize(width: 200, height: 80)
        )

        for pin in [imagePin, colorPin, textPin] {
            let contentView = try #require(pin.window.contentView)
            let center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
            let hitView = contentView.hitTest(center)
            #expect(hitView === contentView)
            #expect(hitView?.acceptsFirstMouse(for: nil) == true)
        }

        // HUD 角标显示时也不得拦截鼠标事件
        imagePin.window.showHUD("120%")
        let imgContent = try #require(imagePin.window.contentView)
        let badgeCenter = CGPoint(x: imgContent.bounds.midX, y: imgContent.bounds.maxY - 16)
        #expect(imgContent.hitTest(badgeCenter) === imgContent)

        manager.closeAll()
    }

    @Test("ImageSaveService.writePNG 原子写出有效 PNG")
    func writePNGAtomically() throws {
        let image = try makeTestImage(width: 16, height: 16)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-test-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }

        try ImageSaveService.writePNG(image, to: url)
        let data = try Data(contentsOf: url)
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }
}
