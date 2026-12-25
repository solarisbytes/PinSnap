import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct PinAnnotationTests {
    private func makeQuadrantImage() throws -> CGImage {
        // 4x4: top-left red, top-right blue, bottom-left green, bottom-right yellow
        var pixels = [UInt8](repeating: 255, count: 4 * 4 * 4)
        for row in 0 ..< 4 {
            for col in 0 ..< 4 {
                let idx = (row * 4 + col) * 4
                if row < 2, col < 2 {
                    pixels[idx] = 255; pixels[idx + 1] = 0; pixels[idx + 2] = 0
                } else if row < 2, col >= 2 {
                    pixels[idx] = 0; pixels[idx + 1] = 0; pixels[idx + 2] = 255
                } else if row >= 2, col < 2 {
                    pixels[idx] = 0; pixels[idx + 1] = 255; pixels[idx + 2] = 0
                } else {
                    pixels[idx] = 255; pixels[idx + 1] = 255; pixels[idx + 2] = 0
                }
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    @Test("Zoomed pin view coordinates and logical coordinates map accurately in both directions")
    func coordinateMappingRoundTrip() {
        let viewSize = CGSize(width: 200, height: 100)
        let logicalSize = CGSize(width: 100, height: 50)
        let viewPoint = CGPoint(x: 60, y: 30)
        let logical = PinAnnotationGeometry.viewToLogical(viewPoint, viewSize: viewSize, logicalSize: logicalSize)
        #expect(logical == CGPoint(x: 30, y: 15))
        let back = PinAnnotationGeometry.logicalToView(logical, viewSize: viewSize, logicalSize: logicalSize)
        #expect(back == viewPoint)
    }

    @Test("Standalone floating toolbar for a very small pin (80×40) fits entirely within the visible screen")
    func toolbarPanelFrameFitsTinyPinWithinScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let tinyPin = CGRect(x: 10, y: 12, width: 80, height: 40)
        let toolbarSize = CGSize(width: 520, height: 64)
        let frame = PinAnnotationGeometry.toolbarPanelFrame(
            toolbarSize: toolbarSize,
            aroundPinFrame: tinyPin,
            visibleFrame: visible
        )
        #expect(frame.width == toolbarSize.width)
        #expect(frame.height == toolbarSize.height)
        #expect(visible.contains(frame))
        // When the pin touches the bottom edge, the toolbar should sit above the pin instead of being clipped
        #expect(frame.minY >= tinyPin.maxY)
    }

    @Test("Confirming re-annotation bakes pixels and resets orientation to zero; cancelling restores losslessly")
    func pinAnnotationConfirmAndCancelLifecycle() throws {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        let image = try makeQuadrantImage()
        let pin = manager.addPin(image: image, frame: CGRect(x: 200, y: 200, width: 120, height: 120))
        manager.pinWindow(pin.window, didRotateBy: 1)
        manager.pinWindowDidFlipHorizontal(pin.window)
        let originalOrientation = pin.orientation
        let originalFrame = pin.window.frame

        // Cancel path: lossless restore
        #expect(manager.beginAnnotation(for: pin))
        let cancelSession = try #require(manager.activeAnnotationSession)
        cancelSession.canvasView.history.append(AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 0, y: 0, width: 120, height: 120)),
            color: .white,
            isFilled: true
        ))
        cancelSession.cancel()
        #expect(manager.activeAnnotationSession == nil)
        #expect(pin.orientation == originalOrientation)
        #expect(pin.window.frame == originalFrame)
        #expect(manager.items.contains { $0.id == pin.id })

        // Confirm path: bake and reset orientation
        #expect(manager.beginAnnotation(for: pin))
        let confirmSession = try #require(manager.activeAnnotationSession)
        confirmSession.canvasView.history.append(AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 0, y: 0, width: 120, height: 120)),
            color: .green,
            isFilled: true
        ))
        confirmSession.confirm()
        #expect(manager.activeAnnotationSession == nil)
        #expect(pin.orientation == .identity)
        if case let .image(updated) = pin.content {
            let bytes = try #require(updated.dataProvider?.data as Data?)
            #expect(bytes[1] >= 190 && bytes[0] < 80) // green channel dominant
        } else {
            Issue.record("Expected an image pin after confirmation")
        }
        manager.closeAll()
    }

    @Test("Space does not confirm-exit in text editing mode; Esc exits annotation only without closing the pin")
    func textEditingSpaceAndEscapeSafety() throws {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        let image = try makeQuadrantImage()
        let pin = manager.addPin(image: image, frame: CGRect(x: 200, y: 200, width: 160, height: 100))

        #expect(manager.beginAnnotation(for: pin))
        let session = try #require(manager.activeAnnotationSession)
        session.canvasView.beginTextInput(at: CGPoint(x: 20, y: 20))
        #expect(session.canvasView.isEditingText)

        if let spaceEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: UInt16(kVK_Space)
        ) {
            session.canvasView.keyDown(with: spaceEvent)
        }
        #expect(manager.activeAnnotationSession != nil)

        session.canvasView.cancelActiveText()
        if let escEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: UInt16(kVK_Escape)
        ) {
            pin.window.keyDown(with: escEvent)
        }
        #expect(manager.activeAnnotationSession == nil)
        #expect(manager.items.contains { $0.id == pin.id })
        manager.closeAll()
    }
}
