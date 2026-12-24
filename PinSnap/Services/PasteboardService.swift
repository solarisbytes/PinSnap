import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// 可选的剪贴板临时 PNG 文件存储，仅在用户显式开启“复制为文件对象”时使用。
final class TempScreenshotFileStore {
    let directoryURL: URL
    let maxRetainedFiles: Int
    private let fileManager: FileManager

    init(
        directoryURL: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapClipboard", isDirectory: true),
        maxRetainedFiles: Int = 5,
        fileManager: FileManager = .default
    ) {
        self.directoryURL = directoryURL
        self.maxRetainedFiles = max(1, maxRetainedFiles)
        self.fileManager = fileManager
    }

    func writeTemporaryPNG(_ image: CGImage) -> URL? {
        Self.writeTemporaryPNG(
            image,
            directoryURL: directoryURL,
            maxRetainedFiles: maxRetainedFiles,
            fileManager: fileManager
        )
    }

    static func writeTemporaryPNG(
        _ image: CGImage,
        directoryURL: URL,
        maxRetainedFiles: Int,
        fileManager: FileManager = .default
    ) -> URL? {
        do {
            try ensureSafeDirectory(at: directoryURL, fileManager: fileManager)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let suffix = UUID().uuidString.prefix(8).lowercased()
            let filename = "PinSnap-\(formatter.string(from: Date()))-\(suffix).png"
            let url = directoryURL.appendingPathComponent(filename)
            guard let data = CFDataCreateMutable(nil, 0),
                  let destination = CGImageDestinationCreateWithData(
                      data,
                      UTType.png.identifier as CFString,
                      1,
                      nil
                  )
            else {
                return nil
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                return nil
            }
            try (data as Data).write(to: url, options: .atomic)
            pruneOldFiles(
                in: directoryURL,
                maxRetainedFiles: maxRetainedFiles,
                protecting: url,
                fileManager: fileManager
            )
            return url
        } catch {
            return nil
        }
    }

    private static func ensureSafeDirectory(at directoryURL: URL, fileManager: FileManager) throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory) {
            let values = try directoryURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isSymbolicLink != true, values.isDirectory == true else {
                throw CocoaError(.fileWriteNoPermission)
            }
        } else {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    /// 仅删除本临时目录内的 PNG 文件，用于取消/失败的文件复制回滚，避免残留或误删其他路径。
    func removeTemporaryPNG(at url: URL) {
        let standardizedDir = directoryURL.standardizedFileURL
        let standardizedFile = url.standardizedFileURL
        guard standardizedFile.deletingLastPathComponent().path == standardizedDir.path,
              standardizedFile.pathExtension.lowercased() == "png"
        else { return }
        try? fileManager.removeItem(at: standardizedFile)
    }

    func pruneOldFiles(protecting protectedURL: URL? = nil) {
        Self.pruneOldFiles(
            in: directoryURL,
            maxRetainedFiles: maxRetainedFiles,
            protecting: protectedURL,
            fileManager: fileManager
        )
    }

    private static func pruneOldFiles(
        in directoryURL: URL,
        maxRetainedFiles: Int,
        protecting protectedURL: URL?,
        fileManager: FileManager
    ) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let sorted = urls.sorted { lhs, rhs in
            if let protectedURL {
                if lhs.standardizedFileURL == protectedURL.standardizedFileURL { return true }
                if rhs.standardizedFileURL == protectedURL.standardizedFileURL { return false }
            }
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            if lDate != rDate { return lDate > rDate }
            return lhs.lastPathComponent > rhs.lastPathComponent
        }
        guard sorted.count > maxRetainedFiles else { return }
        for stale in sorted.dropFirst(maxRetainedFiles) {
            try? fileManager.removeItem(at: stale)
        }
    }

    func cleanupAll() {
        guard fileManager.fileExists(atPath: directoryURL.path) else { return }
        try? fileManager.removeItem(at: directoryURL)
    }
}

enum PasteboardPinPayload {
    case image(CGImage)
    case color(hex: String, color: SRGBColor)
    case text(String)
}

@MainActor
final class PasteboardService {
    private let pasteboard: NSPasteboard
    let tempFileStore: TempScreenshotFileStore

    init(pasteboard: NSPasteboard = .general, tempFileStore: TempScreenshotFileStore = TempScreenshotFileStore()) {
        self.pasteboard = pasteboard
        self.tempFileStore = tempFileStore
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

    /// 将渲染后的 PNG 写入临时目录并复制 file:// URL 到剪贴板，便于粘贴至 Finder 或聊天工具。
    @discardableResult
    func writeImageAsFileURL(_ image: CGImage) -> Bool {
        guard image.width > 0, image.height > 0,
              let url = tempFileStore.writeTemporaryPNG(image)
        else {
            return false
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }

    /// 异步将 PNG 编码写入临时目录并返回文件 URL；此步骤绝不触碰剪贴板，便于取消后安全丢弃结果。
    func writeTemporaryPNGAsync(_ image: CGImage) async -> URL? {
        guard image.width > 0, image.height > 0, !Task.isCancelled else { return nil }
        let directoryURL = tempFileStore.directoryURL
        let maxRetained = tempFileStore.maxRetainedFiles
        let url = await Task.detached(priority: .userInitiated) {
            TempScreenshotFileStore.writeTemporaryPNG(
                image,
                directoryURL: directoryURL,
                maxRetainedFiles: maxRetained
            )
        }.value
        if Task.isCancelled, let url {
            tempFileStore.removeTemporaryPNG(at: url)
            return nil
        }
        return url
    }

    /// 在主线程将已生成的临时 PNG 文件 URL 写入剪贴板。
    @discardableResult
    func writeImageFileURL(_ url: URL) -> Bool {
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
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
