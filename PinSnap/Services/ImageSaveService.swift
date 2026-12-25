import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ImageSaveResult {
    case saved(URL)
    case cancelled
    case failed(String)
}

enum QuickSaveResult {
    case saved(URL)
    case needsDirectorySelection(String)
    case failed(String)
}

@MainActor
private final class PendingSaveRequest {
    let panel: NSSavePanel
    let scopedDirectory: URL?
    let previousActivationPolicy: NSApplication.ActivationPolicy?
    let formatAccessory: SaveFormatAccessoryController?
    let fixedFormat: ImageExportFormat
    var continuation: CheckedContinuation<SaveTarget?, Never>?
    var isCompleted = false

    init(
        panel: NSSavePanel,
        scopedDirectory: URL?,
        previousActivationPolicy: NSApplication.ActivationPolicy?,
        formatAccessory: SaveFormatAccessoryController? = nil,
        fixedFormat: ImageExportFormat = .png
    ) {
        self.panel = panel
        self.scopedDirectory = scopedDirectory
        self.previousActivationPolicy = previousActivationPolicy
        self.formatAccessory = formatAccessory
        self.fixedFormat = fixedFormat
    }

    var resolvedFormat: ImageExportFormat {
        formatAccessory?.selectedFormat ?? fixedFormat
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

/// 快捷保存与多格式导出服务：支持 NSSavePanel 多格式保存、显式授权目录静默保存与可选自动保存。
@MainActor
final class ImageSaveService {
    private static let lastDirectoryBookmarkKey = "save.lastDirectoryBookmark"
    private let defaults: UserDefaults
    let savePreferencesStore: SavePreferencesStore
    private let defaultActivationController: SavePanelActivationControlling = NSAppActivationPolicyController()
    private var pendingSave: PendingSaveRequest?

    /// 测试可替换 panel.begin，不弹出真实保存面板；回调传入最终选择的 URL（取消为 nil）。
    var panelRunner: (@MainActor (NSSavePanel, @escaping (URL?) -> Void) -> Void)?
    /// 测试可替换激活策略控制器，验证保存面板打开/关闭时的策略恢复语义。
    var activationController: SavePanelActivationControlling?
    /// 测试可替换静默保存写入实现，验证并发保存串行化与取消语义。
    var quickSaveWriter: (@MainActor (CGImage, URL) async throws -> Void)?

    private var isQuickSaveInFlight = false
    private var quickSaveWaiters: [CheckedContinuation<Void, Never>] = []

    var hasActiveSavePanel: Bool { pendingSave != nil }

    init(
        defaults: UserDefaults = .standard,
        savePreferencesStore: SavePreferencesStore? = nil
    ) {
        self.defaults = defaults
        self.savePreferencesStore = savePreferencesStore ?? SavePreferencesStore(defaults: defaults)
    }

    static func defaultFileName(date: Date = Date(), format: ImageExportFormat = .png) -> String {
        if format == .png {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            return "PinSnap \(formatter.string(from: date)).png"
        }
        return SaveFileNameTemplate.fileName(
            template: SaveFileNameTemplate.defaultTemplate,
            date: date,
            format: format
        )
    }

    /// 弹出多格式保存面板（默认使用偏好设置中的格式与命名模板）。
    func saveImageWithPanelAsync(
        _ image: CGImage,
        preferredFormat: ImageExportFormat? = nil,
        quality: Double? = nil
    ) async -> ImageSaveResult {
        let prefs = savePreferencesStore.load()
        let format = preferredFormat ?? prefs.defaultFormat
        let effectiveQuality = SavePreferences.clampedQuality(quality ?? prefs.compressionQuality)
        return await performPanelSave(
            image,
            preferredFormat: format,
            quality: effectiveQuality
        )
    }

    /// 使用通过 NSOpenPanel 显式授权的默认目录进行无弹窗静默快捷保存。
    func quickSaveAsync(_ image: CGImage, date: Date = Date()) async -> QuickSaveResult {
        await acquireQuickSaveSlot()
        defer { releaseQuickSaveSlot() }
        guard !Task.isCancelled else { return .failed(L10n.tr("save.error.cancelled")) }
        let prefs = savePreferencesStore.load()
        let format = ImageExportFormat.isSupported(prefs.defaultFormat) ? prefs.defaultFormat : .png
        let quality = SavePreferences.clampedQuality(prefs.compressionQuality)

        switch savePreferencesStore.resolveAuthorizedDirectory() {
        case .notConfigured:
            return .needsDirectorySelection(L10n.tr("save.error.noDefaultDirectory"))
        case let .staleOrInvalid(message):
            return .needsDirectorySelection(message)
        case let .authorized(directoryURL, stopAccessing):
            defer { stopAccessing() }
            guard let targetURL = SaveFileNameTemplate.resolveUniqueURL(
                in: directoryURL,
                template: prefs.fileNameTemplate,
                date: date,
                format: format
            ) else {
                return .failed(L10n.tr("save.error.uniqueName"))
            }
            return await writeQuickSave(image, to: targetURL, format: format, quality: quality)
        }
    }

    /// 仅当开启自动保存且未显式跳过时静默落盘；否则返回 nil。
    func autoSaveIfEnabledAsync(
        _ image: CGImage,
        skip: Bool = false,
        date: Date = Date()
    ) async -> QuickSaveResult? {
        guard !skip, savePreferencesStore.load().autoSaveEnabled else { return nil }
        return await quickSaveAsync(image, date: date)
    }

    private func acquireQuickSaveSlot() async {
        if !isQuickSaveInFlight {
            isQuickSaveInFlight = true
            return
        }
        await withCheckedContinuation { continuation in
            quickSaveWaiters.append(continuation)
        }
    }

    private func releaseQuickSaveSlot() {
        if quickSaveWaiters.isEmpty {
            isQuickSaveInFlight = false
        } else {
            let next = quickSaveWaiters.removeFirst()
            next.resume()
        }
    }

    private func writeQuickSave(
        _ image: CGImage,
        to url: URL,
        format: ImageExportFormat,
        quality: Double
    ) async -> QuickSaveResult {
        do {
            try Task.checkCancellation()
            let writer = quickSaveWriter
            let writeTask: Task<Void, Error> = if let writer {
                Task { @MainActor in
                    try await writer(image, url)
                }
            } else {
                Task.detached(priority: .userInitiated) {
                    try PerformanceSignpost.measure("QuickSaveImage") {
                        try ImageExportEncoder.writeImage(image, to: url, format: format, quality: quality)
                    }
                }
            }
            try await withTaskCancellationHandler {
                try await writeTask.value
            } onCancel: {
                writeTask.cancel()
            }
            try Task.checkCancellation()
            return .saved(url)
        } catch is CancellationError {
            return .failed(L10n.tr("save.error.cancelled"))
        } catch {
            return .failed(L10n.format("save.error.failedWithDetail", error.localizedDescription))
        }
    }

    private func performPanelSave(
        _ image: CGImage,
        preferredFormat: ImageExportFormat,
        quality: Double
    ) async -> ImageSaveResult {
        guard pendingSave == nil else {
            return .failed(L10n.tr("save.error.panelBusy"))
        }
        let target = await selectSaveTarget(preferredFormat: preferredFormat)
        guard let target else { return .cancelled }
        defer { target.scopedDirectory?.stopAccessingSecurityScopedResource() }

        do {
            try Task.checkCancellation()
            // 仅写入 NSSavePanel 返回的已授权 URL，避免改扩展名后绕过覆盖确认或丢失 Powerbox 授权。
            let url = target.url
            let format = target.format
            let writeTask = Task.detached(priority: .userInitiated) {
                try PerformanceSignpost.measure("SavePNG") {
                    try ImageExportEncoder.writeImage(image, to: url, format: format, quality: quality)
                }
            }
            try await withTaskCancellationHandler {
                try await writeTask.value
            } onCancel: {
                writeTask.cancel()
            }
            try Task.checkCancellation()
            saveLastDirectoryBookmark(for: url.deletingLastPathComponent())
            return .saved(url)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failed(L10n.format("save.error.failedWithDetail", error.localizedDescription))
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

    private func selectSaveTarget(preferredFormat: ImageExportFormat) async -> SaveTarget? {
        guard pendingSave == nil else { return nil }
        let format = ImageExportFormat.isSupported(preferredFormat) ? preferredFormat : .png
        let panel = makeSavePanel(format: format)
        let accessory = SaveFormatAccessoryController(panel: panel, initialFormat: format)
        panel.accessoryView = accessory.containerView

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
            previousActivationPolicy: previousPolicy,
            formatAccessory: accessory,
            fixedFormat: format
        )
        pendingSave = pending
        return await awaitSavePanel(pending)
    }

    private func makeSavePanel(format: ImageExportFormat) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.utType]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        let template = savePreferencesStore.load().fileNameTemplate
        let counter: Int? = template.contains("{counter}") ? 1 : nil
        panel.nameFieldStringValue = SaveFileNameTemplate.fileName(
            template: template,
            format: format,
            counter: counter
        )
        panel.title = L10n.tr("save.panel.title")
        panel.prompt = L10n.tr("save.panel.confirm")
        return panel
    }

    private func awaitSavePanel(_ pending: PendingSaveRequest) async -> SaveTarget? {
        await withTaskCancellationHandler {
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
                    panelRunner(pending.panel, completion)
                } else {
                    pending.panel.begin { [weak panel = pending.panel] response in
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
            continuation.resume(returning: SaveTarget(
                url: selectedURL,
                scopedDirectory: pending.scopedDirectory,
                format: pending.resolvedFormat
            ))
        } else {
            pending.scopedDirectory?.stopAccessingSecurityScopedResource()
            continuation.resume(returning: nil)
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
