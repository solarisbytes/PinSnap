import AppKit
import CoreGraphics

enum PasteboardPinPayload {
    case image(CGImage)
    case color(hex: String, color: SRGBColor)
    case text(String)
}

@MainActor
final class PasteboardService {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// 写入图像，NSImage 的 size 使用屏幕 point 尺寸，保证粘贴到预览等应用时物理尺寸正常。
    @discardableResult
    func writeImage(_ image: CGImage, pointSize: CGSize) -> Bool {
        guard image.width > 0, image.height > 0, pointSize.width > 0, pointSize.height > 0 else {
            return false
        }
        pasteboard.clearContents()
        let nsImage = NSImage(cgImage: image, size: pointSize)
        return pasteboard.writeObjects([nsImage])
    }

    /// 写入纯文本（取色 HEX、OCR 结果、文本卡片复制）。
    @discardableResult
    func writeString(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    /// 按优先级读取剪贴板内容：图像 → 合法颜色 hex 文本 → 普通纯文本 → nil。
    func readPinPayload() -> PasteboardPinPayload? {
        if let cgImage = readImage() {
            return .image(cgImage)
        }
        if let string = pasteboard.string(forType: .string) {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let parsed = ColorConversion.parseHex(trimmed) {
                return .color(hex: parsed.hex, color: parsed.color)
            }
            return .text(string)
        }
        return nil
    }

    private func readImage() -> CGImage? {
        if let data = pasteboard.data(forType: .png), let image = NSImage(data: data) {
            return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        if let data = pasteboard.data(forType: .tiff), let image = NSImage(data: data) {
            return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage]
        if let first = images?.first {
            return first.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return nil
    }
}
