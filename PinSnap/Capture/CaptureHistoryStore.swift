import CoreGraphics
import Foundation

/// 单条截图历史记录：仅保存裁剪后的独立底图与相对标注元数据，不持有整屏原图。
struct CaptureHistoryEntry: Equatable, Sendable, Identifiable {
    let id: UUID
    let croppedBaseImage: CGImage
    let localSelectionRect: CGRect
    let globalSelectionRect: CGRect
    let relativeAnnotations: [AnnotationItem]
    let exportStyle: ExportStyle
    let estimatedByteCount: Int
    let createdAt: Date

    init(
        id: UUID = UUID(),
        croppedBaseImage: CGImage,
        localSelectionRect: CGRect,
        globalSelectionRect: CGRect,
        relativeAnnotations: [AnnotationItem] = [],
        exportStyle: ExportStyle = .none,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.croppedBaseImage = croppedBaseImage
        self.localSelectionRect = localSelectionRect
        self.globalSelectionRect = globalSelectionRect
        self.relativeAnnotations = relativeAnnotations
        self.exportStyle = exportStyle
        estimatedByteCount = max(
            croppedBaseImage.bytesPerRow * croppedBaseImage.height,
            croppedBaseImage.width * croppedBaseImage.height * 4
        )
        self.createdAt = createdAt
    }

    static func == (lhs: CaptureHistoryEntry, rhs: CaptureHistoryEntry) -> Bool {
        lhs.id == rhs.id
    }
}

/// 历史回放时裁剪图在当前屏幕容器内的适配布局计算（纯函数）。
enum CaptureHistoryLayout {
    static func replayRect(for originalLocalRect: CGRect, in containerBounds: CGRect) -> CGRect {
        let std = originalLocalRect.standardized
        guard containerBounds.width > 0, containerBounds.height > 0,
              std.width > 0, std.height > 0
        else {
            return CGRect(origin: containerBounds.origin, size: .zero)
        }
        if std.width <= containerBounds.width, std.height <= containerBounds.height {
            let originX = min(max(std.minX, containerBounds.minX), containerBounds.maxX - std.width)
            let originY = min(max(std.minY, containerBounds.minY), containerBounds.maxY - std.height)
            return CGRect(origin: CGPoint(x: originX, y: originY), size: std.size)
        }
        let fitScale = min(containerBounds.width / std.width, containerBounds.height / std.height)
        let width = std.width * fitScale
        let height = std.height * fitScale
        let originX = containerBounds.midX - width / 2
        let originY = containerBounds.midY - height / 2
        return CGRect(x: originX, y: originY, width: width, height: height)
    }
}

/// 内存态截图历史栈：按条数上限与总像素字节预算执行 FIFO 淘汰，退出应用即清空。
@MainActor
final class CaptureHistoryStore {
    static let defaultMaxCount = 20
    static let defaultMaxTotalBytes = 96 * 1024 * 1024

    let maxCount: Int
    let maxTotalBytes: Int
    private(set) var entries: [CaptureHistoryEntry] = []
    private(set) var totalBytes: Int = 0

    var count: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }

    init(maxCount: Int = defaultMaxCount, maxTotalBytes: Int = defaultMaxTotalBytes) {
        self.maxCount = max(1, maxCount)
        self.maxTotalBytes = max(1, maxTotalBytes)
    }

    /// 入栈新记录；单条图像超出总预算时拒绝入栈并返回 false。
    @discardableResult
    func record(_ entry: CaptureHistoryEntry) -> Bool {
        guard entry.estimatedByteCount <= maxTotalBytes else { return false }
        entries.append(entry)
        totalBytes += entry.estimatedByteCount
        while entries.count > maxCount || totalBytes > maxTotalBytes {
            guard let removed = entries.first else { break }
            entries.removeFirst()
            totalBytes = max(0, totalBytes - removed.estimatedByteCount)
        }
        return true
    }

    func clear() {
        entries.removeAll()
        totalBytes = 0
    }
}
