import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct MultiScreenCaptureTests {
    private struct TestRGB {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
    }

    private struct TestRGBA {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
        let alpha: UInt8
    }

    private func makeSolidImage(width: Int, height: Int, rgb: TestRGB) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = rgb.red
            pixels[index + 1] = rgb.green
            pixels[index + 2] = rgb.blue
            pixels[index + 3] = 255
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    private func readPixel(_ image: CGImage, px: Int, py: Int) throws -> TestRGBA {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = (py * image.width + px) * 4
        return TestRGBA(red: bytes[offset], green: bytes[offset + 1], blue: bytes[offset + 2], alpha: bytes[offset + 3])
    }

    @Test("Unaligned dual-screen selections with mixed 1x/2x DPI and negative-origin coordinates stitch correctly")
    func mixedDPINegativeOriginStitching() throws {
        let leftImage = try makeSolidImage(width: 100, height: 80, rgb: TestRGB(red: 255, green: 0, blue: 0))
        let rightImage = try makeSolidImage(width: 200, height: 200, rgb: TestRGB(red: 0, green: 0, blue: 255))
        let leftTile = DisplayCaptureTile(
            displayID: 1,
            frame: CGRect(x: -100, y: 20, width: 100, height: 80),
            scale: 1,
            image: leftImage
        )
        let rightTile = DisplayCaptureTile(
            displayID: 2,
            frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            scale: 2,
            image: rightImage
        )
        let layout = try #require(MultiScreenLayout(tiles: [leftTile, rightTile], primaryDisplayID: 2))
        #expect(layout.unionFrame == CGRect(x: -100, y: 0, width: 200, height: 100))
        #expect(layout.virtualBoundsInPrimarySpace == CGRect(x: -100, y: 0, width: 200, height: 100))

        let crossRect = CGRect(x: -20, y: 20, width: 40, height: 40)
        let stitched = try #require(MultiScreenStitcher.render(
            selectionGlobalRect: crossRect,
            layout: layout,
            annotationsInPrimaryLocal: []
        ))
        #expect(stitched.width == 80 && stitched.height == 80)

        let leftPixel = try readPixel(stitched, px: 10, py: 40)
        let rightPixel = try readPixel(stitched, px: 70, py: 40)
        #expect(leftPixel.red > 240 && leftPixel.blue < 10)
        #expect(rightPixel.blue > 240 && rightPixel.red < 10)

        let leftOnly = CGRect(x: -80, y: 30, width: 30, height: 20)
        let single = try #require(MultiScreenStitcher.render(
            selectionGlobalRect: leftOnly,
            layout: layout,
            annotationsInPrimaryLocal: []
        ))
        #expect(single.width == 30 && single.height == 20)
    }

    @Test("Cross-screen pixel budget protection downsamples proportionally for oversized selections")
    func outputScaleRespectsPixelBudget() throws {
        let leftImg = try makeSolidImage(width: 200, height: 100, rgb: TestRGB(red: 255, green: 0, blue: 0))
        let rightImg = try makeSolidImage(width: 200, height: 100, rgb: TestRGB(red: 0, green: 255, blue: 0))
        let left = DisplayCaptureTile(
            displayID: 1,
            frame: CGRect(x: -100, y: 0, width: 100, height: 50),
            scale: 2,
            image: leftImg
        )
        let right = DisplayCaptureTile(
            displayID: 2,
            frame: CGRect(x: 0, y: 0, width: 100, height: 50),
            scale: 2,
            image: rightImg
        )
        let scale = MultiScreenStitcher.effectiveOutputScale(
            for: CGRect(x: -100, y: 0, width: 200, height: 50),
            intersectingTiles: [left, right],
            maxPixelCount: 10000
        )
        #expect(scale < 2.0)
        let total = (200 * scale) * (50 * scale)
        #expect(total <= 10100)
    }

    @Test("Multi-screen CaptureSession creates multiple overlay windows and closes them all at once on cancel")
    func multiScreenSessionClosesAllOverlayWindows() throws {
        let leftImg = try makeSolidImage(width: 100, height: 100, rgb: TestRGB(red: 20, green: 20, blue: 20))
        let rightImg = try makeSolidImage(width: 100, height: 100, rgb: TestRGB(red: 40, green: 40, blue: 40))
        let left = DisplayCaptureTile(
            displayID: 10,
            frame: CGRect(x: -100, y: 0, width: 100, height: 100),
            scale: 1,
            image: leftImg
        )
        let right = DisplayCaptureTile(
            displayID: 20,
            frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            scale: 1,
            image: rightImg
        )
        let layout = try #require(MultiScreenLayout(tiles: [left, right], primaryDisplayID: 20))
        let session = CaptureSession(multiScreenLayout: layout)
        #expect(session.overlayWindows.count == 2)
        #expect(session.secondaryViews.count == 1)

        session.selectionView.selectionRect = CGRect(x: -30, y: 10, width: 60, height: 40)
        #expect(session.selectionView.hasValidSelection)
        #expect(session.croppedImage()?.width == 60)
        #expect(session.finish(reason: .cancel))
        #expect(session.isFinished)
        #expect(session.overlayWindows.allSatisfy { !$0.isVisible })
    }

    private func makeManager() -> CaptureManager {
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let board = NSPasteboard(name: NSPasteboard.Name("PinSnapTests.MultiScreen.\(UUID().uuidString)"))
        return CaptureManager(
            permissionService: StubScreenPermission(),
            screenCaptureService: StubScreenCapture(),
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: pinManager
        )
    }

    @Test(
        "Secondary-screen solid selection scroll capture uses secondary displayID, frame, and local crop"
    )
    func scrollCaptureOnSecondaryScreenUsesMatchingTile() throws {
        let leftImage = try makeSolidImage(width: 200, height: 100, rgb: TestRGB(red: 255, green: 0, blue: 0))
        let rightImage = try makeSolidImage(width: 400, height: 200, rgb: TestRGB(red: 0, green: 0, blue: 255))
        let left = DisplayCaptureTile(
            displayID: 10,
            frame: CGRect(x: -200, y: 0, width: 200, height: 100),
            scale: 1,
            image: leftImage
        )
        let right = DisplayCaptureTile(
            displayID: 20,
            frame: CGRect(x: 0, y: 0, width: 200, height: 100),
            scale: 2,
            image: rightImage
        )
        let layout = try #require(MultiScreenLayout(tiles: [left, right], primaryDisplayID: 20))
        let session = CaptureSession(multiScreenLayout: layout)
        defer { _ = session.finish(reason: .cancel) }
        let manager = makeManager()

        session.selectionView.selectionRect = CGRect(x: -160, y: 20, width: 80, height: 40)
        let request = try #require(manager.makeScrollCaptureRequest(from: session, displayID: 20))
        #expect(request.displayID == 10)
        #expect(request.screenFrame == left.frame)
        #expect(request.localSelectionRect == CGRect(x: 40, y: 20, width: 80, height: 40))
        let initialCrop = try #require(request.initialCroppedImage)
        #expect(initialCrop.width == 80)
        let sample = try readPixel(initialCrop, px: 40, py: 20)
        #expect(sample.red > 240 && sample.blue < 10)

        session.selectionView.selectionRect = CGRect(x: -20, y: 20, width: 60, height: 40)
        #expect(manager.makeScrollCaptureRequest(from: session, displayID: 20) == nil)
    }

    @Test("All secondary and primary overlay windows hide and restore during the save panel")
    func savePanelHidesAndRestoresAllOverlayWindows() async throws {
        let leftImage = try makeSolidImage(width: 100, height: 100, rgb: TestRGB(red: 20, green: 20, blue: 20))
        let rightImage = try makeSolidImage(width: 100, height: 100, rgb: TestRGB(red: 40, green: 40, blue: 40))
        let left = DisplayCaptureTile(
            displayID: 10,
            frame: CGRect(x: -100, y: 0, width: 100, height: 100),
            scale: 1,
            image: leftImage
        )
        let right = DisplayCaptureTile(
            displayID: 20,
            frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            scale: 1,
            image: rightImage
        )
        let layout = try #require(MultiScreenLayout(tiles: [left, right], primaryDisplayID: 20))
        let manager = makeManager()
        manager.ordersOverlayFront = true
        let session = CaptureSession(multiScreenLayout: layout)
        session.selectionView.selectionRect = CGRect(x: -80, y: 10, width: 50, height: 40)
        manager.configureAndStartSession(session)
        defer { manager.cancelActiveSession() }

        var allHiddenDuringSave = false
        manager.savePNGHandler = { _ in
            allHiddenDuringSave = session.overlayWindows.allSatisfy { !$0.isVisible }
            return .cancelled
        }
        manager.handleSavePNG(from: session)
        await manager.savePNGTask?.value

        #expect(allHiddenDuringSave)
        #expect(!session.isFinished)
        #expect(session.overlayWindows.allSatisfy { $0.isVisible })
    }

    @Test(
        "Secondary-screen color picking, magnifier, toolbar, and text input map to secondary content and window"
    )
    func secondaryScreenInteractionUsesSecondaryHost() throws {
        let leftImage = try makeSolidImage(width: 100, height: 100, rgb: TestRGB(red: 255, green: 0, blue: 0))
        let rightImage = try makeSolidImage(width: 200, height: 200, rgb: TestRGB(red: 0, green: 0, blue: 255))
        let left = DisplayCaptureTile(
            displayID: 10,
            frame: CGRect(x: -100, y: 0, width: 100, height: 100),
            scale: 1,
            image: leftImage
        )
        let right = DisplayCaptureTile(
            displayID: 20,
            frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            scale: 2,
            image: rightImage
        )
        let layout = try #require(MultiScreenLayout(tiles: [left, right], primaryDisplayID: 20))
        let session = CaptureSession(multiScreenLayout: layout)
        defer { _ = session.finish(reason: .cancel) }
        let view = session.selectionView
        let secondary = try #require(session.secondaryViews.first)

        view.lastMagnifierCursorPoint = CGPoint(x: -50, y: 50)
        var picked: String?
        view.onPickColor = { picked = $0 }
        view.handleColorPickKey()
        #expect(picked == "#FF0000")

        view.refreshMagnifier(at: CGPoint(x: -50, y: 50))
        #expect(!secondary.magnifierView.isHidden)
        #expect(view.magnifierView.isHidden)
        view.refreshMagnifier(at: CGPoint(x: 50, y: 50))
        #expect(secondary.magnifierView.isHidden)

        view.selectionRect = CGRect(x: -90, y: 20, width: 80, height: 50)
        view.layoutToolbar()
        #expect(view.toolbarView.superview === secondary)
        let toolbarCenter = CGPoint(x: view.toolbarView.frame.midX, y: view.toolbarView.frame.midY)
        let primaryLocalToolbarPoint = CGPoint(
            x: toolbarCenter.x + view.toolbarHostOriginInPrimaryLocal.x,
            y: toolbarCenter.y + view.toolbarHostOriginInPrimaryLocal.y
        )
        #expect(view.isPointOverToolbar(primaryLocalToolbarPoint))

        view.beginTextInput(at: CGPoint(x: -70, y: 45))
        let field = try #require(view.activeTextField)
        #expect(field.superview === secondary)
        #expect(secondary.bounds.intersects(field.frame))
        field.stringValue = "Cross-screen text"
        view.commitActiveTextIfNeeded()
        #expect(view.activeTextField == nil)
        #expect(view.annotations.contains { item in
            if case let .text(_, content, _) = item.kind { return content == "Cross-screen text" }
            return false
        })
    }
}

private final class StubScreenPermission: ScreenCapturePermissionProviding {
    let isGranted = true
    func requestAccess() -> Bool { true }
    func openSystemSettings() -> Bool { false }
}

private struct StubScreenCapture: ScreenCapturing {
    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        throw CancellationError()
    }
}
