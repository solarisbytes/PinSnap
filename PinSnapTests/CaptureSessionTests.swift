import AppKit
@testable import PinSnap
import Testing

@MainActor
struct CaptureSessionTests {
    private func makeTestImage(width: Int, height: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 128, count: width * height * 4)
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

    @Test(
        "Copy and pin do not finish session without selection; cancel is idempotent and calls back once"
    )
    func finishValidationAndCancelIdempotency() throws {
        let screenFrame = CGRect(x: -1920, y: 0, width: 800, height: 600)
        // 2x image: 1600 x 1200
        let image = try makeTestImage(width: 1600, height: 1200)
        let session = CaptureSession(screenFrame: screenFrame, image: image)

        var reasons: [CaptureSession.FinishReason] = []
        session.onFinish = { _, reason in reasons.append(reason) }

        session.finish(reason: .copy)
        session.finish(reason: .pin)
        #expect(!session.isFinished)
        #expect(reasons.isEmpty)

        // Set a 10pt x 10pt selection (20px x 20px at 2x)
        session.selectionView.selectionRect = CGRect(x: 100, y: 50, width: 10, height: 10)
        session.finish(reason: .copy)
        session.finish(reason: .cancel)
        #expect(session.isFinished)
        #expect(reasons.count == 1)
        #expect(reasons.first == .copy)

        let globalRect = try #require(session.selectionGlobalRect())
        #expect(globalRect == CGRect(x: -1820, y: 50, width: 10, height: 10))
        #expect(session.croppedImage()?.width == 20)
        #expect(session.croppedImage()?.height == 20)
    }

    @Test("First toolbar layout sets a valid size first and produces no zero-height constraint state")
    func toolbarInitialLayoutUsesNonZeroFrame() throws {
        let image = try makeTestImage(width: 800, height: 600)
        let view = SelectionView(image: image, screenSize: CGSize(width: 800, height: 600))
        view.selectionRect = CGRect(x: 100, y: 100, width: 200, height: 120)
        view.layoutToolbar()

        #expect(!view.toolbarView.isHidden)
        #expect(view.toolbarView.frame.width > 200)
        #expect(view.toolbarView.frame.height > 20)
        #expect(abs(view.toolbarView.frame.size.width - view.toolbarView.fittingSize.width) < 1)
        #expect(abs(view.toolbarView.frame.size.height - view.toolbarView.fittingSize.height) < 1)
    }

    @Test("Clicking the outer half of a selection handle or the maxX/maxY edge keeps the selection intact")
    func handleMouseDownPrioritizesHandlesOverContains() throws {
        let image = try makeTestImage(width: 800, height: 600)
        let view = SelectionView(image: image, screenSize: CGSize(width: 800, height: 600))
        let original = CGRect(x: 100, y: 100, width: 200, height: 150)

        // Handle center is at minX (100); the outer 2pt is still within hitRadius (6pt).
        view.selectionRect = original
        view.handleMouseDown(at: CGPoint(x: 98, y: 175))
        #expect(view.selectionRect == original)

        // The top-right corner (maxX, maxY) is false for CGRect.contains but should still hit the resize handle.
        view.selectionRect = original
        view.handleMouseDown(at: CGPoint(x: original.maxX, y: original.maxY))
        #expect(view.selectionRect == original)

        // A point away from the selection and handles should start a new selection and clear the old one.
        view.selectionRect = original
        view.handleMouseDown(at: CGPoint(x: 10, y: 10))
        #expect(view.selectionRect == .zero)
    }
}
