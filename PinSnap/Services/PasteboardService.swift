import AppKit
import CoreGraphics

@MainActor
final class PasteboardService {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// 写入图像，NSImage 的 size 使用屏幕 point 尺寸，保证粘贴到预览等应用时物理尺寸正常。
    @discardableResult
    func writeImage(_ image: CGImage, pointSize: CGSize) -> Bool {
        pasteboard.clearContents()
        let nsImage = NSImage(cgImage: image, size: pointSize)
        return pasteboard.writeObjects([nsImage])
    }
}
