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

    private func makeHeadlessPinManager() -> PinManager {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        return manager
    }

    @Test("restoreAllMouseEvents counts only actually restored pins and is idempotent; closeAll clears all pins")
    func restoreMouseEventsCountAndCloseAll() throws {
        let manager = makeHeadlessPinManager()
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

    @Test("Non-image pins ignore rotation; image pins restore after 4 rotations")
    func rotationOnlyAppliesToImagePins() throws {
        let manager = makeHeadlessPinManager()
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

    @Test("Pin horizontal/vertical flips apply only to image pins and sync to copy/save/OCR/barcode export")
    func flipOnlyAppliesToImagePinsAndExportsMatchOrientation() throws {
        let manager = makeHeadlessPinManager()
        var pixels: [UInt8] = [
            255, 0, 0, 255, 0, 0, 255, 255,
            0, 255, 0, 255, 255, 255, 0, 255
        ]
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: 2,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 8,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        let image = try #require(ctx.makeImage())

        let imagePin = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 40, height: 40))
        let colorPin = manager.addPin(
            content: .color(hex: "#FF0000", color: .red),
            frame: CGRect(x: 200, y: 100, width: 100, height: 80),
            baseSize: CGSize(width: 100, height: 80)
        )

        manager.pinWindowDidFlipHorizontal(colorPin.window)
        manager.pinWindowDidFlipVertical(colorPin.window)
        #expect(colorPin.orientation == .identity)

        manager.pinWindowDidFlipHorizontal(imagePin.window)
        #expect(imagePin.isFlippedHorizontal)
        #expect(imagePin.window.orientation.isFlippedHorizontal)

        var copied: CGImage?
        var saved: CGImage?
        var ocrImage: CGImage?
        var barcodeImage: CGImage?
        manager.onCopyImage = { img, _ in copied = img }
        manager.onSaveImage = { saved = $0 }
        manager.onOCR = { ocrImage = $0 }
        manager.onBarcode = { barcodeImage = $0 }

        manager.pinWindowDidRequestCopy(imagePin.window)
        manager.pinWindowDidRequestSavePNG(imagePin.window)
        manager.pinWindowDidRequestOCR(imagePin.window)
        manager.pinWindowDidRequestBarcode(imagePin.window)

        let expected = try #require(RenderEngine.renderTransformed(image: image, orientation: imagePin.orientation))
        let expectedBytes = try #require(expected.dataProvider?.data as Data?)
        for exported in [copied, saved, ocrImage, barcodeImage] {
            let unwrapped = try #require(exported)
            #expect(try #require(unwrapped.dataProvider?.data as Data?) == expectedBytes)
        }
        // top-left should become the original top-right blue
        #expect(expectedBytes[0] < 10 && expectedBytes[2] > 240)
        manager.closeAll()
    }

    @Test("PasteboardService isolates pasteboard priority and invalid-write protection")
    func pasteboardPriorityAndValidation() async {
        let name = NSPasteboard.Name("io.github.solarisbytes.PinSnap.test.\(UUID().uuidString)")
        let board = NSPasteboard(name: name)
        defer { board.releaseGlobally() }

        let service = PasteboardService(pasteboard: board)
        #expect(await service.readPinPayload() == nil)
        #expect(service.writeString("hello"))
        #expect(!service.writeString(""))
        let textPayload = await service.readPinPayload()
        if case let .text(value) = textPayload {
            #expect(value == "hello")
        } else {
            Issue.record("Writing an empty string should not corrupt the existing pasteboard")
        }

        #expect(service.writeString("#00FF00"))
        let colorPayload = await service.readPinPayload()
        if case let .color(hex, _) = colorPayload {
            #expect(hex == "#00FF00")
        } else {
            Issue.record("Expected parsing as a color payload")
        }

        // Whitespace-only text returns nil
        #expect(service.writeString("   \n\t  "))
        #expect(await service.readPinPayload() == nil)

        // Image priority is higher than color/text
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
            if case .image = await service.readPinPayload() {
                // ok
            } else {
                Issue.record("When image and color text coexist, parsing should prefer the image payload")
            }
        }
    }

    @Test("Oversized pasteboard image metadata and overly long text are rejected before decoding and layout")
    func oversizedClipboardPayloadsAreRejectedBeforeFullDecode() async throws {
        let image = try makeTestImage(width: 8, height: 8)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        #expect(throws: PasteboardImageReadError.tooLarge) {
            try PasteboardService.decodeImage(pngData: png, tiffData: nil, maxPixelCount: 32)
        }
        #expect(throws: PasteboardImageReadError.undecodable) {
            try PasteboardService.decodeImage(pngData: Data("not an image".utf8), tiffData: nil)
        }

        let name = NSPasteboard.Name("io.github.solarisbytes.PinSnap.limit.\(UUID().uuidString)")
        let board = NSPasteboard(name: name)
        defer { board.releaseGlobally() }
        board.setString(String(repeating: "a", count: PasteboardService.maxTextByteCount + 1), forType: .string)
        let service = PasteboardService(pasteboard: board)
        #expect(await service.readPinPayload() == nil)
        #expect(service.lastReadErrorMessage?.contains(L10n.format(
            "pasteboard.textTooLongPin",
            PasteboardService.maxTextByteCount / 1024
        )) == true)
    }

    @Test("Pin opacity limits, click-through notifications, and post-rotation scaling behave correctly")
    func pinOpacityMouseThroughAndRotatedZoom() throws {
        let manager = makeHeadlessPinManager()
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

    @Test("The pin's actual hit view accepts the first mouse event so the first drag works without focus")
    func pinContentViewAcceptsFirstMouse() throws {
        let manager = makeHeadlessPinManager()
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

        // The HUD badge must not intercept mouse events when shown
        imagePin.window.showHUD("120%")
        let imgContent = try #require(imagePin.window.contentView)
        let badgeCenter = CGPoint(x: imgContent.bounds.midX, y: imgContent.bounds.maxY - 16)
        #expect(imgContent.hitTest(badgeCenter) === imgContent)

        manager.closeAll()
    }

    @Test(
        "PNG cancels before final atomic replacement, keeps original target, and cleans temporary files"
    )
    func writePNGAbortsBeforeCommitOnCancellation() async throws {
        let image = try makeTestImage(width: 16, height: 16)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-cancel-write-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("target.png")
        try Data("healthy-old-file".utf8).write(to: url)

        let worker = Task.detached {
            try ImageExportEncoder.writeImage(image, to: url, format: .png, quality: 1.0) {
                withUnsafeCurrentTask { task in task?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) {
            _ = try await worker.value
        }

        #expect(try Data(contentsOf: url) == Data("healthy-old-file".utf8))
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files == ["target.png"])
    }

    @Test("After cancelling the async save panel, ignore late callbacks and do not write the target file")
    func asyncSavePanelCancellationClosesPendingPanel() async throws {
        let suiteName = "PinSnapTests.SavePanel.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let service = ImageSaveService(defaults: defaults)
        var completionToCall: ((URL?) -> Void)?
        service.panelRunner = { _, completion in
            completionToCall = completion
        }

        let targetURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("should-not-exist-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: targetURL) }
        let image = try makeTestImage(width: 8, height: 8)
        let saveTask = Task { await service.saveImageWithPanelAsync(image, preferredFormat: .png) }
        // panelRunner is called synchronously on MainActor; after Task.yield the first suspension registration is
        // complete.
        for _ in 0 ..< 1000 where completionToCall == nil {
            await Task.yield()
        }
        #expect(completionToCall != nil)
        #expect(service.hasActiveSavePanel)

        service.cancelActiveSave()
        let result = await saveTask.value
        guard case .cancelled = result else {
            Issue.record("Expected cancelling the save panel to return .cancelled")
            return
        }
        #expect(!service.hasActiveSavePanel)
        completionToCall?(targetURL)
        #expect(!FileManager.default.fileExists(atPath: targetURL.path))
    }

    @Test("ImageSaveService.writePNG atomically writes a valid PNG")
    func writePNGAtomically() throws {
        let image = try makeTestImage(width: 16, height: 16)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-write-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("output.png")
        defer { try? FileManager.default.removeItem(at: directory) }

        try Data("original file that should be atomically replaced".utf8).write(to: url)
        try ImageExportEncoder.writeImage(image, to: url, format: .png, quality: 1.0)
        let data = try Data(contentsOf: url)
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(FileManager.default.fileExists(atPath: url.path))
        let siblings = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(!siblings.contains { $0.hasPrefix(".PinSnap-") && $0.hasSuffix(".png") })
    }
}
