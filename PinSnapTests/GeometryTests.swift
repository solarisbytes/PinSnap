import CoreGraphics
@testable import PinSnap
import Testing

struct GeometryTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test("任意方向拖拽生成的选区均规范化为正宽高原点矩形且不越界")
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

    @Test("移动选区不会超出当前屏幕")
    func moveClampedToBounds() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        let movedLeft = SelectionGeometry.move(rect: rect, proposedOrigin: CGPoint(x: -50, y: 50), in: bounds)
        #expect(movedLeft.origin == CGPoint(x: 0, y: 50))
        let movedTopRight = SelectionGeometry.move(rect: rect, proposedOrigin: CGPoint(x: 990, y: 790), in: bounds)
        #expect(movedTopRight.maxX == bounds.maxX)
        #expect(movedTopRight.maxY == bounds.maxY)
    }

    @Test("手柄缩放遵守最小尺寸与边界限制")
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
        #expect(draggedLeftTooFar.minX == 280) // maxX(300) - minSize(20)，左边界拖过右边界时停在最小宽度
        #expect(draggedLeftTooFar.width == 20)
        #expect(draggedLeftTooFar.maxY == 800) // clamp 到屏幕顶边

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

    @Test("尺寸标签靠近屏幕顶部时翻到选区下方且不超出可视区域")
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

    @Test("手柄命中测试支持四角与四条整边，且与选区内部命中互不混淆")
    func handleHitTesting() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 200)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 300, y: 300), in: rect) == .topRight)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 100, y: 200), in: rect) == .left)
        // 非边中点的整边位置也应命中
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 140, y: 300), in: rect) == .top)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 260, y: 100), in: rect) == .bottom)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 100, y: 140), in: rect) == .left)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 300, y: 260), in: rect) == .right)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 200, y: 200), in: rect) == nil)
        // 小选区内部中心仍可拖动，不会被边框 hitRadius 吞掉
        let tinySquare = CGRect(x: 100, y: 100, width: 10, height: 10)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 105, y: 105), in: tinySquare) == nil)
        let thinStrip = CGRect(x: 100, y: 100, width: 200, height: 10)
        #expect(SelectionGeometry.hitTestHandle(at: CGPoint(x: 200, y: 105), in: thinStrip) == nil)
    }
}
