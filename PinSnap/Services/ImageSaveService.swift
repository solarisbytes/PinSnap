import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ImageSaveResult {
    case saved(URL)
    case cancelled
    case failed(String)
}

private typealias SaveTarget = (url: URL, scopedDirectory: URL?)

@MainActor
private final class PendingSaveRequest {
    let panel: NSSavePanel
    let scopedDirectory: URL?
    let previousActivationPolicy: NSApplication.ActivationPolicy?
    var continuation: CheckedContinuation<SaveTarget?, Never>?
    var isCompleted = false

    init(
        panel: NSSavePanel,
        scopedDirectory: URL?,
        previousActivationPolicy: NSApplication.ActivationPolicy?
    ) {
        self.panel = panel
        self.scopedDirectory = scopedDirectory
        self.previousActivationPolicy = previousActivationPolicy
    }
}

/// 注入式激活策略控制器，便于单元测试验证 `NSSavePanel` 期间的策略升降与恢复顺序而不修改真实 Dock 行为。
@MainActor
protocol SavePanelActivationControlling: AnyObject {
    func activateForSavePanel() -> NSApplication.ActivationPolicy?
    func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?)
}

@MainActor
private final class NSAppActivationPolicyController: SavePanelActivationControlling {
    func activateForSavePanel() -> NSApplication.ActivationPolicy? {
        let current = NSApp.activationPolicy()
        let previousPolicy = current == .regular ? nil : current
        if previousPolicy != nil {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
        return previousPolicy
    }

    func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?) {
        guard let previousPolicy else { return }
        NSApp.setActivationPolicy(previousPolicy)
    }
}

/// 快捷保存 PNG 服务：通过 NSSavePanel 选择位置，并使用 security-scoped bookmark 记住上次保存目录。
@MainActor
final class ImageSaveService {
    private static let lastDirectoryBookmarkKey = "save.lastDirectoryBookmark"
    private let defaults: UserDefaults
    private let defaultActivationController: SavePanelActivationControlling = NSAppActivationPolicyController()
    private var pendingSave: PendingSaveRequest?

    /// 测试可替换 panel.begin，不弹出真实保存面板；回调传入最终选择的 URL（取消为 nil）。
    var panelRunner: (@MainActor (NSSavePanel, @escaping (URL?) -> Void) -> Void)?
    /// 测试可替换激活策略控制器，验证保存面板打开/关闭时的策略恢复语义。
    var activationController: SavePanelActivationControlling?

    var hasActiveSavePanel: Bool { pendingSave != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func defaultFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "PinSnap \(formatter.string(from: date)).png"
    }

    /// 异步选择目标并后台写盘；取消会关闭未完成的 panel，并在最终原子替换前再次阻止提交。
    func savePNGAsync(_ image: CGImage) async -> ImageSaveResult {
        guard pendingSave == nil else {
            return .failed("已有保存窗口正在处理，请先完成或关闭该窗口")
        }
        guard let target = await selectSaveTarget() else { return .cancelled }
        defer { target.scopedDirectory?.stopAccessingSecurityScopedResource() }

        do {
            try Task.checkCancellation()
            let url = target.url
            let writeTask = Task.detached(priority: .userInitiated) {
                try PerformanceSignpost.measure("SavePNG") {
                    try Self.writePNG(image, to: url)
                }
            }
            try await withTaskCancellationHandler {
                try await writeTask.value
            } onCancel: {
                writeTask.cancel()
            }
            try Task.checkCancellation()
            saveLastDirectoryBookmark(for: target.url.deletingLastPathComponent())
            return .saved(target.url)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failed("保存失败：\(error.localizedDescription)")
        }
    }

    func cancelActiveSave() {
        guard let pending = pendingSave else { return }
        completePendingSave(pending, selectedURL: nil)
        if NSApp.modalWindow === pending.panel {
            NSApp.abortModal()
        }
        pending.panel.close()
    }

    private func selectSaveTarget() async -> SaveTarget? {
        guard pendingSave == nil else { return nil }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.defaultFileName()
        panel.title = "保存截图为 PNG"
        panel.prompt = "保存"

        let restoredDirectory = PerformanceSignpost.measure("SaveRestoreDir") {
            restoreLastDirectory()
        }
        if let restoredDirectory {
            panel.directoryURL = restoredDirectory
        }
        let previousPolicy = activateForSavePanelIfNeeded()
        let pending = PendingSaveRequest(
            panel: panel,
            scopedDirectory: restoredDirectory,
            previousActivationPolicy: previousPolicy
        )
        pendingSave = pending

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending.continuation = continuation
                if Task.isCancelled {
                    completePendingSave(pending, selectedURL: nil)
                    return
                }
                let completion: @MainActor (URL?) -> Void = { [weak self, weak pending] selectedURL in
                    guard let self, let pending else { return }
                    completePendingSave(pending, selectedURL: selectedURL)
                }
                if let panelRunner {
                    panelRunner(panel, completion)
                } else {
                    panel.begin { [weak panel] response in
                        Task { @MainActor in
                            guard let panel else { completion(nil); return }
                            completion(response == .OK ? panel.url : nil)
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelActiveSave()
            }
        }
    }

    private func activateForSavePanelIfNeeded() -> NSApplication.ActivationPolicy? {
        if let activationController {
            return activationController.activateForSavePanel()
        }
        guard panelRunner == nil else { return nil }
        // LSUIElement(.accessory) 应用弹出进程外 NSSavePanel 时，若不临时切为 .regular，
        // 首次点击保存按钮可能丢失焦点响应；测试注入 panelRunner 时默认不改动应用激活策略。
        return defaultActivationController.activateForSavePanel()
    }

    private func completePendingSave(_ pending: PendingSaveRequest, selectedURL: URL?) {
        guard pendingSave === pending, !pending.isCompleted, let continuation = pending.continuation else { return }
        pending.isCompleted = true
        pending.continuation = nil
        pendingSave = nil
        let controller = activationController ?? (panelRunner == nil ? defaultActivationController : nil)
        controller?.restoreAfterSavePanel(previousPolicy: pending.previousActivationPolicy)
        if let selectedURL {
            continuation.resume(returning: (selectedURL, pending.scopedDirectory))
        } else {
            pending.scopedDirectory?.stopAccessingSecurityScopedResource()
            continuation.resume(returning: nil)
        }
    }

    nonisolated static func writePNG(
        _ image: CGImage,
        to url: URL,
        beforeCommit: (() throws -> Void)? = nil
    ) throws {
        try Task.checkCancellation()
        // 先编码到沙盒始终可写的系统临时目录，避免在 NSSavePanel 仅授权单文件的外部目录创建同级临时文件触发 EPERM。
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnap-Save-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard let destination = CGImageDestinationCreateWithURL(
            tempURL as CFURL,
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

        // 编码完成后、提交目标前最后检查取消，确保取消路径不会留下已写入或损坏文件。
        try Task.checkCancellation()
        try beforeCommit?()
        try Task.checkCancellation()
        try commitTemporaryFile(at: tempURL, to: url)
    }

    private nonisolated static func commitTemporaryFile(at tempURL: URL, to destinationURL: URL) throws {
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: destinationURL.path) {
                _ = try fileManager.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: destinationURL)
            }
        } catch {
            // App Sandbox Powerbox 单文件授权或跨卷移动不支持在父目录换名时，直接将已校验的 PNG 数据写入授权目标文件（不建同级临时文件）。
            let encodedData = try Data(contentsOf: tempURL, options: .mappedIfSafe)
            try encodedData.write(to: destinationURL, options: [])
        }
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
