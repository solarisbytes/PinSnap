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

    @Test("无有效选区时复制与贴图不结束会话，取消幂等且只回调一次")
    func finishValidationAndCancelIdempotency() throws {
        let screenFrame = CGRect(x: -1920, y: 0, width: 800, height: 600)
        // 2x 图像：1600 x 1200
        let image = try makeTestImage(width: 1600, height: 1200)
        let session = CaptureSession(screenFrame: screenFrame, image: image)

        var reasons: [CaptureSession.FinishReason] = []
        session.onFinish = { _, reason in reasons.append(reason) }

        session.finish(reason: .copy)
        session.finish(reason: .pin)
        #expect(!session.isFinished)
        #expect(reasons.isEmpty)

        // 写入 10pt x 10pt 的选区（2x 下即 20px x 20px）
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

    @Test("首次布局工具栏先设置有效尺寸且不产生零高度约束状态")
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

    @Test("点击选区手柄外半边或 maxX/maxY 边缘时保持选区不被清空")
    func handleMouseDownPrioritizesHandlesOverContains() throws {
        let image = try makeTestImage(width: 800, height: 600)
        let view = SelectionView(image: image, screenSize: CGSize(width: 800, height: 600))
        let original = CGRect(x: 100, y: 100, width: 200, height: 150)

        // 手柄中心位于 minX (100)，外侧 2pt 仍在 hitRadius (6pt) 内。
        view.selectionRect = original
        view.handleMouseDown(at: CGPoint(x: 98, y: 175))
        #expect(view.selectionRect == original)

        // 右上角 (maxX, maxY) 在 CGRect.contains 中为 false，但仍应命中缩放手柄。
        view.selectionRect = original
        view.handleMouseDown(at: CGPoint(x: original.maxX, y: original.maxY))
        #expect(view.selectionRect == original)

        // 远离选区及手柄的位置应进入新建选区并清空旧选区。
        view.selectionRect = original
        view.handleMouseDown(at: CGPoint(x: 10, y: 10))
        #expect(view.selectionRect == .zero)
    }
}
