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

        #expect(manager.items.count == 2)
        #expect(manager.restoreAllMouseEvents() == 1)
        #expect(!pinA.window.ignoresMouseEvents)
        #expect(!pinB.window.ignoresMouseEvents)
        #expect(manager.restoreAllMouseEvents() == 0)

        manager.closeAll()
        #expect(manager.items.isEmpty)
    }
}
