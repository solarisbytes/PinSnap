import CoreGraphics
import Foundation

enum AnnotationTool: CaseIterable, Sendable {
    case select
    case rectangle
    case roundedRectangle
    case ellipse
    case line
    case arrow
    case freehand
    case highlighter
    case text
    case stepCounter
    case magnifier
    case mosaic
    case blur
    case eraser

    var usesColor: Bool {
        switch self {
        case .rectangle, .roundedRectangle, .ellipse, .line, .arrow, .freehand,
             .highlighter, .text, .stepCounter, .magnifier:
            true
        case .select, .mosaic, .blur, .eraser:
            false
        }
    }

    var usesLineWidth: Bool {
        switch self {
        case .rectangle, .roundedRectangle, .ellipse, .line, .arrow, .freehand, .highlighter:
            true
        case .select, .text, .stepCounter, .magnifier, .mosaic, .blur, .eraser:
            false
        }
    }

    var usesLineStyle: Bool {
        switch self {
        case .rectangle, .roundedRectangle, .ellipse, .line, .arrow, .freehand:
            true
        case .select, .highlighter, .text, .stepCounter, .magnifier, .mosaic, .blur, .eraser:
            false
        }
    }

    var usesFillMode: Bool {
        switch self {
        case .rectangle, .roundedRectangle, .ellipse: true
        case .select, .line, .arrow, .freehand, .highlighter, .text, .stepCounter, .magnifier, .mosaic, .blur, .eraser:
            false
        }
    }

    var usesArrowStyle: Bool {
        self == .arrow
    }

    var usesFontSize: Bool {
        self == .text
    }

    var usesTextStyle: Bool {
        self == .text
    }

    var usesOpacity: Bool {
        switch self {
        case .rectangle, .roundedRectangle, .ellipse, .line, .arrow, .freehand, .highlighter, .text, .stepCounter:
            true
        case .select, .magnifier, .mosaic, .blur, .eraser:
            false
        }
    }

    var usesMagnifierStyle: Bool {
        self == .magnifier
    }
}

enum AnnotationLineStyle: String, CaseIterable, Equatable, Sendable {
    case solid
    case dashed
    case dotted
}

enum AnnotationArrowStyle: String, CaseIterable, Equatable, Sendable {
    case single
    case double
}

enum MagnifierShape: String, CaseIterable, Equatable, Sendable {
    case circle
    case square
}

struct AnnotationTextStyle: Equatable, Sendable {
    var backgroundColor: SRGBColor?
    var strokeColor: SRGBColor?
    var strokeWidth: CGFloat

    static let none = AnnotationTextStyle(backgroundColor: nil, strokeColor: nil, strokeWidth: 0)

    init(backgroundColor: SRGBColor? = nil, strokeColor: SRGBColor? = nil, strokeWidth: CGFloat = 0) {
        self.backgroundColor = backgroundColor
        self.strokeColor = strokeColor
        self.strokeWidth = max(0, strokeWidth)
    }
}

enum AnnotationKind: Equatable, Sendable {
    case rectangle(rect: CGRect)
    case roundedRectangle(rect: CGRect, cornerRadius: CGFloat)
    case ellipse(rect: CGRect)
    case line(start: CGPoint, end: CGPoint)
    case arrow(start: CGPoint, end: CGPoint)
    case freehand(points: [CGPoint])
    case highlighter(points: [CGPoint])
    case text(origin: CGPoint, content: String, fontSize: CGFloat)
    case stepCounter(center: CGPoint, number: Int, radius: CGFloat)
    case magnifier(
        sourceRect: CGRect,
        targetRect: CGRect,
        magnification: CGFloat,
        shape: MagnifierShape,
        showBorder: Bool,
        showConnector: Bool
    )
    case mosaic(rect: CGRect)
    case blur(rect: CGRect)
}

/// 统一存储在原始截图局部 AppKit point 坐标系中的标注模型。
struct AnnotationItem: Equatable, Sendable, Identifiable {
    let id: UUID
    let kind: AnnotationKind
    let color: SRGBColor
    let lineWidth: CGFloat
    let opacity: CGFloat
    let lineStyle: AnnotationLineStyle
    let arrowStyle: AnnotationArrowStyle
    let textStyle: AnnotationTextStyle
    let isFilled: Bool

    init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        color: SRGBColor = .red,
        lineWidth: CGFloat = 3,
        opacity: CGFloat = 1.0,
        lineStyle: AnnotationLineStyle = .solid,
        arrowStyle: AnnotationArrowStyle = .single,
        textStyle: AnnotationTextStyle = .none,
        isFilled: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.color = color
        self.lineWidth = lineWidth
        self.opacity = min(max(opacity, 0.1), 1.0)
        self.lineStyle = lineStyle
        self.arrowStyle = arrowStyle
        self.textStyle = textStyle
        self.isFilled = isFilled
    }
}

/// 仅属于单个 CaptureSession 的标注撤销/重做栈。
struct AnnotationHistory: Sendable {
    static let maxUndoDepth = 100

    private(set) var annotations: [AnnotationItem] = []
    private var undoStack: [[AnnotationItem]] = []
    private var redoStack: [[AnnotationItem]] = []

    init(initialAnnotations: [AnnotationItem] = []) {
        annotations = initialAnnotations
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoCount: Int { undoStack.count }

    /// 下一个序号标注编号：取现有序号最大值 + 1，删除/撤销后不静默重排已有编号。
    var nextStepNumber: Int {
        var maxNumber = 0
        for item in annotations {
            if case let .stepCounter(_, number, _) = item.kind {
                maxNumber = max(maxNumber, number)
            }
        }
        return maxNumber + 1
    }

    mutating func append(_ item: AnnotationItem) {
        pushUndoSnapshot()
        redoStack.removeAll()
        annotations.append(item)
    }

    /// 预览拖拽期间直接替换标注，不写入撤销栈；结束时再调用 `commitChange(previousAnnotations:)`。
    mutating func previewReplace(id: UUID, with updated: AnnotationItem) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        annotations[index] = updated
    }

    /// 仅在最终结果与拖拽前不同时提交单个撤销快照。
    mutating func commitChange(previousAnnotations: [AnnotationItem]) {
        guard annotations != previousAnnotations else { return }
        undoStack.append(previousAnnotations)
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
        redoStack.removeAll()
    }

    @discardableResult
    mutating func replace(id: UUID, with updated: AnnotationItem) -> Bool {
        guard let index = annotations.firstIndex(where: { $0.id == id }),
              annotations[index] != updated
        else { return false }
        pushUndoSnapshot()
        redoStack.removeAll()
        annotations[index] = updated
        return true
    }

    @discardableResult
    mutating func previewRemove(id: UUID) -> Bool {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return false }
        annotations.remove(at: index)
        return true
    }

    @discardableResult
    mutating func remove(id: UUID) -> Bool {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return false }
        pushUndoSnapshot()
        redoStack.removeAll()
        annotations.remove(at: index)
        return true
    }

    mutating func clear() {
        guard !annotations.isEmpty else { return }
        pushUndoSnapshot()
        redoStack.removeAll()
        annotations.removeAll()
    }

    private mutating func pushUndoSnapshot() {
        undoStack.append(annotations)
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(annotations)
        annotations = previous
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(annotations)
        annotations = next
        return true
    }

    mutating func reset() {
        annotations.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
