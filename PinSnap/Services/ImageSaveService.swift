import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ImageSaveResult {
    case saved(URL)
    case cancelled
    case failed(String)
}

/// 快捷保存 PNG 服务：通过 NSSavePanel 选择位置，并使用 security-scoped bookmark 记住上次保存目录。
@MainActor
final class ImageSaveService {
    private static let lastDirectoryBookmarkKey = "save.lastDirectoryBookmark"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func defaultFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "PinSnap \(formatter.string(from: date)).png"
    }

    func savePNG(_ image: CGImage) -> ImageSaveResult {
        guard let target = selectSaveTarget() else { return .cancelled }
        defer { target.scopedDirectory?.stopAccessingSecurityScopedResource() }

        do {
            try PerformanceSignpost.measure("SavePNG") {
                try Self.writePNG(image, to: target.url)
            }
            saveLastDirectoryBookmark(for: target.url.deletingLastPathComponent())
            return .saved(target.url)
        } catch {
            return .failed("保存失败：\(error.localizedDescription)")
        }
    }

    /// 异步保存 PNG：主线程展示 NSSavePanel 获取授权后，将 PNG 编码与落盘移至后台线程，避免阻塞 UI。
    func savePNGAsync(_ image: CGImage) async -> ImageSaveResult {
        guard let target = selectSaveTarget() else { return .cancelled }
        defer { target.scopedDirectory?.stopAccessingSecurityScopedResource() }

        do {
            let url = target.url
            try await Task.detached(priority: .userInitiated) {
                try PerformanceSignpost.measure("SavePNG") {
                    try Self.writePNG(image, to: url)
                }
            }.value
            saveLastDirectoryBookmark(for: target.url.deletingLastPathComponent())
            return .saved(target.url)
        } catch {
            return .failed("保存失败：\(error.localizedDescription)")
        }
    }

    private func selectSaveTarget() -> (url: URL, scopedDirectory: URL?)? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.defaultFileName()
        panel.title = "保存截图为 PNG"
        panel.prompt = "保存"

        let restoredDirectory = restoreLastDirectory()
        if let restoredDirectory {
            panel.directoryURL = restoredDirectory
        }

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let targetURL = panel.url else {
            restoredDirectory?.stopAccessingSecurityScopedResource()
            return nil
        }
        return (targetURL, restoredDirectory)
    }

    nonisolated static func writePNG(_ image: CGImage, to url: URL) throws {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw NSError(
                domain: "PinSnap.ImageSave",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "无法创建 PNG 文件目标。"]
            )
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(
                domain: "PinSnap.ImageSave",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "编码 PNG 数据失败，请重试。"]
            )
        }
        try (buffer as Data).write(to: url, options: .atomic)
    }

    private func restoreLastDirectory() -> URL? {
        guard let data = defaults.data(forKey: Self.lastDirectoryBookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ), url.startAccessingSecurityScopedResource() else {
            defaults.removeObject(forKey: Self.lastDirectoryBookmarkKey)
            return nil
        }
        if isStale {
            saveLastDirectoryBookmark(for: url)
        }
        return url
    }

    private func saveLastDirectoryBookmark(for directoryURL: URL) {
        if let bookmark = try? directoryURL.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            defaults.set(bookmark, forKey: Self.lastDirectoryBookmarkKey)
        }
    }
}
