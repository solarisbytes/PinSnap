import CoreGraphics
import Foundation

enum AnnotationTool: CaseIterable, Sendable {
    case select
    case rectangle
    case ellipse
    case arrow
    case freehand
    case text
    case mosaic
    case blur

    var usesColor: Bool {
        switch self {
        case .rectangle, .ellipse, .arrow, .freehand, .text: true
        case .select, .mosaic, .blur: false
        }
    }

    var usesLineWidth: Bool {
        switch self {
        case .rectangle, .ellipse, .arrow, .freehand: true
        case .select, .text, .mosaic, .blur: false
        }
    }

    var usesFontSize: Bool {
        self == .text
    }
}

enum AnnotationKind: Equatable, Sendable {
    case rectangle(rect: CGRect)
    case ellipse(rect: CGRect)
    case arrow(start: CGPoint, end: CGPoint)
    case freehand(points: [CGPoint])
    case text(origin: CGPoint, content: String, fontSize: CGFloat)
    case mosaic(rect: CGRect)
    case blur(rect: CGRect)
}

/// 统一存储在原始截图局部 AppKit point 坐标系中的标注模型。
struct AnnotationItem: Equatable, Sendable, Identifiable {
    let id: UUID
    let kind: AnnotationKind
    let color: SRGBColor
    let lineWidth: CGFloat

    init(id: UUID = UUID(), kind: AnnotationKind, color: SRGBColor = .red, lineWidth: CGFloat = 3) {
        self.id = id
        self.kind = kind
        self.color = color
        self.lineWidth = lineWidth
    }
}

/// 仅属于单个 CaptureSession 的标注撤销/重做栈。
struct AnnotationHistory: Sendable {
    static let maxUndoDepth = 100

    private(set) var annotations: [AnnotationItem] = []
    private var undoStack: [[AnnotationItem]] = []
    private var redoStack: [[AnnotationItem]] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoCount: Int { undoStack.count }

    mutating func append(_ item: AnnotationItem) {
        pushUndoSnapshot()
        redoStack.removeAll()
        annotations.append(item)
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
