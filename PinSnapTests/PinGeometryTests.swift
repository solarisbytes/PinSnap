import CoreGraphics
@testable import PinSnap
import Testing

struct PinGeometryTests {
    @Test("zoomedFrame 保持锚点对应的图像位置不变并限制 10%～1000%")
    func zoomAroundAnchorAndClamp() {
        let initial = CGRect(x: 100, y: 200, width: 200, height: 100)
        let anchor = CGPoint(x: 150, y: 250) // normalized (0.25, 0.5)
        let result = PinGeometry.zoomedFrame(
            currentFrame: initial,
            baseSize: CGSize(width: 200, height: 100),
            currentScale: 1.0,
            proposedScale: 2.0,
            anchorInGlobal: anchor
        )
        #expect(result.scale == 2.0)
        #expect(result.frame.width == 400)
        #expect(result.frame.height == 200)
        #expect(abs(result.frame.minX - 50) < 0.001)
        #expect(abs(result.frame.minY - 150) < 0.001)

        #expect(PinGeometry.clampedScale(0.01) == 0.1)
        #expect(PinGeometry.clampedScale(50) == 10.0)
        #expect(PinGeometry.clampedOpacity(0.0) == 0.1)
        #expect(PinGeometry.clampedOpacity(2.0) == 1.0)
    }

    @Test("rotatedFrame 保持中心不变并交换宽高")
    func rotatePreservesCenter() {
        let frame = CGRect(x: 100, y: 200, width: 300, height: 100)
        let rotated = PinGeometry.rotatedFrame(currentFrame: frame)
        #expect(rotated.width == 100)
        #expect(rotated.height == 300)
        #expect(abs(rotated.midX - frame.midX) < 0.001)
        #expect(abs(rotated.midY - frame.midY) < 0.001)
        #expect(PinGeometry.normalizedQuarterTurns(-1) == 3)
        #expect(PinGeometry.normalizedQuarterTurns(5) == 1)
    }

    @Test("initialImagePointSize 限制在可视区域 80% 并保持宽高比")
    func initialImagePointSizeRespectsLimit() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let small = PinGeometry.initialImagePointSize(
            pixelSize: CGSize(width: 400, height: 200),
            screenScale: 2.0,
            visibleFrame: visible
        )
        #expect(small == CGSize(width: 200, height: 100))

        let huge = PinGeometry.initialImagePointSize(
            pixelSize: CGSize(width: 4000, height: 2000),
            screenScale: 2.0,
            visibleFrame: visible
        )
        #expect(huge.width == 800)
        #expect(huge.height == 400)
    }

    @Test("clampFrame 将断开副屏上的贴图拉回可见屏幕")
    func clampOffscreenPinBackToVisibleScreen() {
        let mainVisible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let offscreen = CGRect(x: -1200, y: 200, width: 300, height: 200)
        let clamped = PinGeometry.clampFrame(offscreen, toVisibleScreens: [mainVisible])
        #expect(mainVisible.contains(clamped))

        let oversized = CGRect(x: -2000, y: 0, width: 2000, height: 1000)
        let fitted = PinGeometry.clampFrame(oversized, toVisibleScreens: [mainVisible])
        #expect(mainVisible.contains(fitted))
        #expect(abs((fitted.width / fitted.height) - 2.0) < 0.01)
    }
}
