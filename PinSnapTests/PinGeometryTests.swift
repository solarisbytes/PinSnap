import CoreGraphics
@testable import PinSnap
import Testing

struct PinGeometryTests {
    @Test("zoomedFrame keeps the image point under the anchor fixed and limits scale to 10%-1000%")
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

    @Test("rotatedFrame keeps the center fixed and swaps width and height")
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

    @Test("initialImagePointSize limits size to 80% of the visible area and preserves aspect ratio")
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

    @Test("clampFrame pulls pins from a disconnected secondary screen back onto a visible screen")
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

    @Test(
        "M9 & L2: Extreme-aspect pins stay >=1pt; shrinking below minScale never zooms in, enlarging stays continuous"
    )
    func extremeAspectRatioAndSubMinScaleZoom() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let ultraWide = PinGeometry.initialImagePointSize(
            pixelSize: CGSize(width: 20000, height: 1),
            screenScale: 1,
            visibleFrame: visible
        )
        #expect(ultraWide.width >= 1 && ultraWide.height >= 1)

        let ultraTall = PinGeometry.initialImagePointSize(
            pixelSize: CGSize(width: 20, height: 40000),
            screenScale: 2,
            visibleFrame: visible
        )
        #expect(ultraTall.width >= 1 && ultraTall.height >= 1)

        let zoomedIn = PinGeometry.zoomedFrame(
            currentFrame: CGRect(x: 100, y: 100, width: 50, height: 25),
            baseSize: CGSize(width: 1000, height: 500),
            currentScale: 0.05,
            proposedScale: 0.06,
            anchorInGlobal: CGPoint(x: 125, y: 112.5)
        )
        #expect(abs(zoomedIn.scale - 0.1) < 0.0001)
        #expect(abs(zoomedIn.frame.width - 100) < 0.1)
        #expect(abs(zoomedIn.frame.height - 50) < 0.1)

        let zoomedOut = PinGeometry.zoomedFrame(
            currentFrame: CGRect(x: 100, y: 100, width: 50, height: 25),
            baseSize: CGSize(width: 1000, height: 500),
            currentScale: 0.05,
            proposedScale: 0.04,
            anchorInGlobal: CGPoint(x: 125, y: 112.5)
        )
        #expect(abs(zoomedOut.scale - 0.05) < 0.0001)
        #expect(zoomedOut.frame == CGRect(x: 100, y: 100, width: 50, height: 25))
    }

    @Test("PinOrientation fully supports the commutation of rotations with horizontal/vertical flips")
    func orientationDihedralGroupComposition() {
        var orientation = PinOrientation.identity
        #expect(orientation.isIdentity)

        orientation = orientation.flippedHorizontally()
        #expect(orientation.isFlippedHorizontal && !orientation.isFlippedVertical)
        orientation = orientation.flippedHorizontally()
        #expect(orientation.isIdentity)

        // R_1 ∘ H = V ∘ R_1
        let flipThenRotate = PinOrientation.identity.flippedHorizontally().rotated(by: 1)
        let rotateThenFlipV = PinOrientation.identity.rotated(by: 1).flippedVertically()
        #expect(flipThenRotate == rotateThenFlipV)
        #expect(flipThenRotate.swapsDimensions)

        // R_3 ∘ V = H ∘ R_3
        let flipVThenRotateCCW = PinOrientation.identity.flippedVertically().rotated(by: -1)
        let rotateCCWThenFlipH = PinOrientation.identity.rotated(by: -1).flippedHorizontally()
        #expect(flipVThenRotateCCW == rotateCCWThenFlipH)

        // Four consecutive rotations restore the original orientation
        let fullTurn = orientation
            .flippedHorizontally()
            .rotated(by: 1)
            .rotated(by: 1)
            .rotated(by: 1)
            .rotated(by: 1)
        #expect(fullTurn == PinOrientation.identity.flippedHorizontally())
    }
}
