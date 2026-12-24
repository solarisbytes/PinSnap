import CoreGraphics
@testable import PinSnap
import Testing

struct AnnotationEditingTests {
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    @Test("hitTest 按顶层优先命中标注")
    func hitTestTopmostFirst() {
        let bottom = AnnotationItem(kind: .rectangle(rect: CGRect(x: 20, y: 20, width: 200, height: 150)))
        let top = AnnotationItem(kind: .stepCounter(center: CGPoint(x: 80, y: 80), number: 1, radius: 14))
        let annotations = [bottom, top]

        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 80, y: 80), in: annotations) == top.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 180, y: 120), in: annotations) == bottom.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 350, y: 250), in: annotations) == nil)
    }

    @Test("hitTest 准确命中箭头线段与自由画笔")
    func hitTestArrowAndFreehand() {
        let arrow = AnnotationItem(kind: .arrow(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 10)))
        let line = AnnotationItem(kind: .freehand(points: [CGPoint(x: 20, y: 60), CGPoint(x: 120, y: 60)]))
        let annotations = [arrow, line]

        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 60, y: 12), in: annotations) == arrow.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 60, y: 62), in: annotations) == line.id)
        #expect(AnnotationEditing.hitTest(point: CGPoint(x: 60, y: 35), in: annotations) == nil)
    }

    @Test("moved 将标注钳制在截图边界内")
    func movedClampsToBounds() {
        let rectItem = AnnotationItem(kind: .rectangle(rect: CGRect(x: 300, y: 200, width: 80, height: 60)))
        let moved = AnnotationEditing.moved(rectItem, by: CGPoint(x: 100, y: 100), in: bounds)
        if case let .rectangle(rect) = moved.kind {
            #expect(rect.maxX <= bounds.maxX)
            #expect(rect.maxY <= bounds.maxY)
        } else {
            Issue.record("期望保持 rectangle 类型")
        }

        let step = AnnotationItem(kind: .stepCounter(center: CGPoint(x: 20, y: 20), number: 3, radius: 14))
        let movedStep = AnnotationEditing.moved(step, by: CGPoint(x: -50, y: -50), in: bounds)
        if case let .stepCounter(center, number, radius) = movedStep.kind {
            #expect(center == .zero)
            #expect(number == 3)
            #expect(radius == 14)
        } else {
            Issue.record("期望保持 stepCounter 类型")
        }
    }

    @Test("resized 支持矩形与箭头控制点调整，且样式更新保留 ID")
    func resizedAndStyleUpdate() {
        let arrow = AnnotationItem(kind: .arrow(start: CGPoint(x: 10, y: 20), end: CGPoint(x: 80, y: 90)))
        let handle = AnnotationEditing.hitTestHandle(at: CGPoint(x: 80, y: 90), for: arrow)
        #expect(handle == .arrowEnd)

        let resizedArrow = AnnotationEditing.resized(
            arrow,
            handle: .arrowEnd,
            to: CGPoint(x: 150, y: 120),
            in: bounds
        )
        #expect(resizedArrow.id == arrow.id)
        if case let .arrow(start, end) = resizedArrow.kind {
            #expect(start == CGPoint(x: 10, y: 20))
            #expect(end == CGPoint(x: 150, y: 120))
        } else {
            Issue.record("期望保持 arrow 类型")
        }

        let textItem = AnnotationItem(kind: .text(origin: CGPoint(x: 10, y: 10), content: "Old", fontSize: 14))
        let restyled = AnnotationEditing.updatedStyle(textItem, color: .blue, fontSize: 26)
        #expect(restyled.color == .blue)
        if case let .text(_, content, fontSize) = restyled.kind {
            #expect(content == "Old")
            #expect(fontSize == 26)
        } else {
            Issue.record("期望保持 text 类型")
        }
    }

    @Test("箭头与手绘标注触边移动保持整体形状不被压扁")
    func movedArrowAndFreehandPreserveShapeAtEdge() {
        let arrow = AnnotationItem(kind: .arrow(start: CGPoint(x: 300, y: 100), end: CGPoint(x: 380, y: 100)))
        let movedArrow = AnnotationEditing.moved(arrow, by: CGPoint(x: 100, y: 0), in: bounds)
        if case let .arrow(start, end) = movedArrow.kind {
            #expect(end.x == bounds.maxX)
            #expect(end.x - start.x == 80)
        } else {
            Issue.record("期望保持 arrow 类型")
        }

        let freehand = AnnotationItem(kind: .freehand(points: [
            CGPoint(x: 320, y: 50),
            CGPoint(x: 350, y: 80),
            CGPoint(x: 380, y: 50)
        ]))
        let movedFreehand = AnnotationEditing.moved(freehand, by: CGPoint(x: 100, y: 0), in: bounds)
        if case let .freehand(points) = movedFreehand.kind {
            #expect(points.count == 3)
            #expect(points[2].x == bounds.maxX)
            #expect(points[2].x - points[0].x == 60)
        } else {
            Issue.record("期望保持 freehand 类型")
        }
    }

    @Test("中文文字标注 boundingRect 使用真实字体度量并可命中右侧字符")
    func cjkTextBoundingAndHitTest() {
        let cjkText = "这是一段中文测试文本"
        let item = AnnotationItem(kind: .text(origin: CGPoint(x: 20, y: 100), content: cjkText, fontSize: 26))
        let rect = AnnotationEditing.boundingRect(for: item)
        #expect(rect.width > 240)
        let rightSidePoint = CGPoint(x: rect.maxX - 10, y: rect.midY)
        #expect(AnnotationEditing.hitTest(point: rightSidePoint, in: [item]) == item.id)
    }

    @MainActor
    @Test("ToolbarView 在 select 工具选中标注时显示对应样式选项并同步高亮")
    func toolbarShowsOptionsForSelectedAnnotation() {
        let toolbar = ToolbarView(frame: CGRect(x: 0, y: 0, width: 420, height: 60))
        toolbar.selectedTool = .select
        toolbar.inspectedAnnotationTool = nil
        #expect(toolbar.fittingSize.height < 50)

        toolbar.inspectedAnnotationTool = .rectangle
        toolbar.selectedColor = .blue
        toolbar.selectedLineWidth = 7
        toolbar.layoutSubtreeIfNeeded()
        #expect(toolbar.fittingSize.height > 50)

        toolbar.inspectedAnnotationTool = nil
        toolbar.layoutSubtreeIfNeeded()
        #expect(toolbar.fittingSize.height < 50)
    }
}
