import CoreGraphics
@testable import PinSnap
import Testing

struct GeometryTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test("Selections dragged in any direction normalize to positive-size origin rectangles within bounds")
    func makeRectNormalizesDirectionAndBounds() {
        let start = CGPoint(x: 300, y: 400)
        let end = CGPoint(x: 100, y: 200)
        #expect(SelectionGeometry.makeRect(from: start, to: end, in: bounds) == CGRect(
            x: 100,
            y: 200,
            width: 200,
            height: 200
        ))
        #expect(SelectionGeometry.makeRect(from: end, to: start, in: bounds) == CGRect(
            x: 100,
            y: 200,
            width: 200,
            height: 200
        ))

        let outside = SelectionGeometry.makeRect(
            from: CGPoint(x: -50, y: 900),
            to: CGPoint(x: 1050, y: -20),
            in: bounds
        )
        #expect(outside == bounds)
    }

    @Test("Moving a selection never leaves the current screen")
    func moveClampedToBounds() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        let movedLeft = SelectionGeometry.move(rect: rect, proposedOrigin: CGPoint(x: -50, y: 50), in: bounds)
        #expect(movedLeft.origin == CGPoint(x: 0, y: 50))
        let movedTopRight = SelectionGeometry.move(rect: rect, proposedOrigin: CGPoint(x: 990, y: 790), in: bounds)
        #expect(movedTopRight.maxX == bounds.maxX)
        #expect(movedTopRight.maxY == bounds.maxY)
    }

    @Test("Handle resizing respects minimum size and boundary limits")
    func resizeHandlesRespectMinimumAndBounds() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 200)
        let minSize = CGSize(width: 20, height: 20)

        let draggedLeftTooFar = SelectionGeometry.resize(
            rect: rect,
            handle: .topLeft,
            to: CGPoint(x: 500, y: 900),
            in: bounds,
            minSize: minSize
        )
        #expect(draggedLeftTooFar
            .minX == 280) // maxX(300) - minSize(20); dragging the left edge past the right stops at minimum width
        #expect(draggedLeftTooFar.width == 20)
        #expect(draggedLeftTooFar.maxY == 800) // Clamped to the screen's top edge

        let bottomRight = SelectionGeometry.resize(
            rect: rect,
            handle: .bottomRight,
            to: CGPoint(x: 400, y: 40),
            in: bounds,
            minSize: minSize
        )
        #expect(bottomRight.maxX == 400)
        #expect(bottomRight.minY == 40)
        #expect(bottomRight.minX == 100)
    }

    @Test("Size label flips below the selection near the top of the screen and stays within the visible area")
    func labelPlacementAvoidsEdges() {
        let labelSize = CGSize(width: 90, height: 22)
        let topSelection = CGRect(x: 10, y: 770, width: 120, height: 20)
        let topLabel = SelectionGeometry.labelFrame(labelSize: labelSize, near: topSelection, in: bounds)
        #expect(topLabel.maxY <= topSelection.minY)
        #expect(topLabel.minX >= bounds.minX)
        #expect(topLabel.maxX <= bounds.maxX)

        let cornerSelection = CGRect(x: 990, y: 10, width: 10, height: 10)
        let cornerLabel = SelectionGeometry.labelFrame(labelSize: labelSize, near: cornerSelection, in: bounds)
        #expect(cornerLabel.minX >= bounds.minX)
        #expect(cornerLabel.maxX <= bounds.maxX)
        #expect(cornerLabel.minY >= bounds.minY)
        #expect(cornerLabel.maxY <= bounds.maxY)
    }

    @Test("Handle hit testing supports four corners and all four edges without confusion with interior hits")
    func handleHitTesting() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 200)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 300, y: 300), in: rect) == .topRight)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 100, y: 200), in: rect) == .left)
        // Positions on an edge away from its midpoint should also hit
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 140, y: 300), in: rect) == .top)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 260, y: 100), in: rect) == .bottom)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 100, y: 140), in: rect) == .left)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 300, y: 260), in: rect) == .right)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 200, y: 200), in: rect) == nil)
        // The center of a small selection remains draggable and is not swallowed by the border hitRadius
        let tinySquare = CGRect(x: 100, y: 100, width: 10, height: 10)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 105, y: 105), in: tinySquare) == nil)
        let thinStrip = CGRect(x: 100, y: 100, width: 200, height: 10)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 200, y: 105), in: thinStrip) == nil)
    }

    @Test(
        "Aspect-locked resizing preserves aspect ratio within bounds; exact-size adjustment keeps the center and clamps"
    )
    func aspectRatioResizeAndExactSize() {
        let rect = CGRect(x: 200, y: 200, width: 200, height: 200)
        let minSize = CGSize(width: 20, height: 20)

        let square = SelectionGeometry.resize(
            rect: rect,
            handle: .bottomRight,
            to: CGPoint(x: 500, y: 120),
            in: bounds,
            minSize: minSize,
            aspectRatio: .square
        )
        #expect(abs(square.width - square.height) < 0.001)
        #expect(square.minX == 200)
        #expect(square.maxY == 400)

        let wide = SelectionGeometry.resize(
            rect: rect,
            handle: .right,
            to: CGPoint(x: 520, y: 300),
            in: bounds,
            minSize: minSize,
            aspectRatio: .sixteenNine
        )
        #expect(abs((wide.width / wide.height) - (16.0 / 9.0)) < 0.01)
        #expect(wide.minX >= bounds.minX && wide.maxX <= bounds.maxX)
        #expect(wide.minY >= bounds.minY && wide.maxY <= bounds.maxY)

        let exact = SelectionGeometry.resizedToSize(
            rect: CGRect(x: 900, y: 700, width: 80, height: 80),
            targetSize: CGSize(width: 300, height: 200),
            in: bounds
        )
        #expect(exact.width == 300)
        #expect(exact.height == 200)
        #expect(exact.maxX == bounds.maxX)
        #expect(exact.maxY == bounds.maxY)
    }

    @Test(
        "Aspect-locked drag past anchor clamps to minimum size instead of flipping; exact size aligns to pixel grid"
    )
    func aspectRatioDragPastAnchorAndPixelSnap() {
        let rect = CGRect(x: 200, y: 200, width: 200, height: 200)
        let minSize = CGSize(width: 20, height: 20)

        let rightPastAnchor = SelectionGeometry.resize(
            rect: rect,
            handle: .right,
            to: CGPoint(x: 50, y: 300),
            in: bounds,
            minSize: minSize,
            aspectRatio: .square
        )
        #expect(rightPastAnchor.minX == 200)
        #expect(rightPastAnchor.width == 20)
        #expect(rightPastAnchor.height == 20)

        let topRightPastAnchor = SelectionGeometry.resize(
            rect: rect,
            handle: .topRight,
            to: CGPoint(x: 50, y: 50),
            in: bounds,
            minSize: minSize,
            aspectRatio: .sixteenNine
        )
        #expect(topRightPastAnchor.minX == 200)
        #expect(topRightPastAnchor.minY == 200)
        #expect(abs(topRightPastAnchor.height - 20) < 0.001)
        #expect(abs((topRightPastAnchor.width / topRightPastAnchor.height) - (16.0 / 9.0)) < 0.001)

        let snapped = SelectionGeometry.resizedToSize(
            rect: CGRect(x: 100.25, y: 100.25, width: 100, height: 100),
            targetSize: CGSize(width: 100, height: 100),
            in: bounds,
            minSize: CGSize(width: 2, height: 2),
            pixelScale: CGSize(width: 2, height: 2)
        )
        #expect(abs((snapped.minX * 2) - (snapped.minX * 2).rounded()) < 0.001)
        #expect(abs((snapped.minY * 2) - (snapped.minY * 2).rounded()) < 0.001)

        let tinyClamped = SelectionGeometry.resizedToSize(
            rect: rect,
            targetSize: CGSize(width: 1, height: 1),
            in: bounds,
            minSize: CGSize(width: 2, height: 2)
        )
        #expect(tinyClamped.width == 2)
        #expect(tinyClamped.height == 2)
    }

    @Test("adjustEdge expands and shrinks in all four directions and clamps strictly to screen bounds and minimum size")
    func adjustEdgeBoundsAndMinSize() {
        let initial = CGRect(x: 100, y: 100, width: 200, height: 150)
        let step = CGSize(width: 10, height: 5)
        let minSize = CGSize(width: 20, height: 20)

        let expandLeft = SelectionGeometry.adjustEdge(
            rect: initial,
            direction: .left,
            shrink: false,
            step: step,
            in: bounds,
            minSize: minSize
        )
        #expect(expandLeft == CGRect(x: 90, y: 100, width: 210, height: 150))

        let shrinkRight = SelectionGeometry.adjustEdge(
            rect: initial,
            direction: .right,
            shrink: true,
            step: step,
            in: bounds,
            minSize: minSize
        )
        #expect(shrinkRight == CGRect(x: 100, y: 100, width: 190, height: 150))

        let expandUpClamped = SelectionGeometry.adjustEdge(
            rect: CGRect(x: 100, y: 700, width: 200, height: 98),
            direction: .up,
            shrink: false,
            step: step,
            in: bounds,
            minSize: minSize
        )
        #expect(expandUpClamped.maxY == bounds.maxY)

        let shrinkDownClamped = SelectionGeometry.adjustEdge(
            rect: CGRect(x: 100, y: 100, width: 200, height: 22),
            direction: .down,
            shrink: true,
            step: step,
            in: bounds,
            minSize: minSize
        )
        #expect(shrinkDownClamped.height == minSize.height)
        #expect(shrinkDownClamped.maxY == 122)
    }

    @Test("Shift constraints support squares in all quadrants, 45° line/arrow snapping, and boundary truncation")
    func shiftConstraintsForShapesAndLines() {
        let start = CGPoint(x: 200, y: 200)
        let sqNE = SelectionGeometry.constrainedRect(
            from: start,
            to: CGPoint(x: 340, y: 260),
            in: bounds,
            lockSquare: true
        )
        #expect(sqNE == CGRect(x: 200, y: 200, width: 140, height: 140))

        let sqSW = SelectionGeometry.constrainedRect(
            from: start,
            to: CGPoint(x: 120, y: 50),
            in: bounds,
            lockSquare: true
        )
        #expect(sqSW == CGRect(x: 50, y: 50, width: 150, height: 150))

        let snappedH = SelectionGeometry.constrainedLineEnd(
            from: start,
            to: CGPoint(x: 320, y: 210),
            in: bounds,
            snapAngles: true
        )
        #expect(abs(snappedH.y - start.y) < 0.001)
        #expect(snappedH.x > start.x)

        let snappedDiag = SelectionGeometry.constrainedLineEnd(
            from: CGPoint(x: 950, y: 750),
            to: CGPoint(x: 1100, y: 920),
            in: bounds,
            snapAngles: true
        )
        #expect(snappedDiag.x <= bounds.maxX && snappedDiag.y <= bounds.maxY)
        #expect(abs((snappedDiag.x - 950) - (snappedDiag.y - 750)) < 0.01)
    }
}
