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

typealias DeferredExportRenderer = @Sendable (ImageExportFormat) throws -> RenderedExportImage

@MainActor
final class PendingSaveRequest {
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

/// Injectable activation policy controller for verifying NSSavePanel policy order without changing Dock behavior.
@MainActor
protocol SavePanelActivationControlling: AnyObject {
    func activateForSavePanel() -> NSApplication.ActivationPolicy?
    func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?)
}

@MainActor
final class NSAppActivationPolicyController: SavePanelActivationControlling {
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

/// Quick-save and multi-format export: NSSavePanel saves, silent saves to authorized directories, and auto-save.
@MainActor
final class ImageSaveService {
    let defaults: UserDefaults
    let savePreferencesStore: SavePreferencesStore
    let defaultActivationController: SavePanelActivationControlling = NSAppActivationPolicyController()
    var pendingSave: PendingSaveRequest?

    /// Tests can replace panel.begin without a real save panel; callback receives the selected URL (nil on cancel).
    var panelRunner: (@MainActor (NSSavePanel, @escaping (URL?) -> Void) -> Void)?
    /// Tests can replace the activation policy controller to verify policy restoration around the save panel.
    var activationController: SavePanelActivationControlling?
    /// Tests can replace the silent-save writer to verify concurrent save serialization and cancellation.
    var quickSaveWriter: (@MainActor (CGImage, URL) async throws -> Void)?

    private var isQuickSaveInFlight = false
    private var quickSaveWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var quickSaveWaiterOrder: [UUID] = []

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

    /// Presents the multi-format save panel (defaults to the format and naming template from preferences).
    func saveImageWithPanelAsync(
        _ image: CGImage,
        preferredFormat: ImageExportFormat? = nil,
        quality: Double? = nil
    ) async -> ImageSaveResult {
        let prefs = savePreferencesStore.load()
        let format = preferredFormat ?? prefs.defaultFormat
        let effectiveQuality = SavePreferences.clampedQuality(quality ?? prefs.compressionQuality)
        return await performPanelSave(
            preferredFormat: format,
            quality: effectiveQuality,
            renderer: { targetFormat in
                RenderedExportImage(image: image, format: targetFormat, isHDRPassthrough: false)
            }
        )
    }

    /// Deferred HDR-aware panel save: resolves representation and renders only after the user finishes in
    /// NSSavePanel and `SaveFormatAccessoryController.selectedFormat` is known.
    func saveDeferredWithPanelAsync(
        initialFormat: ImageExportFormat,
        quality: Double? = nil,
        onFormatResolved: (@MainActor (ImageExportFormat) -> Void)? = nil,
        renderer: @escaping DeferredExportRenderer
    ) async -> ImageSaveResult {
        let prefs = savePreferencesStore.load()
        let effectiveQuality = SavePreferences.clampedQuality(quality ?? prefs.compressionQuality)
        return await performPanelSave(
            preferredFormat: initialFormat,
            quality: effectiveQuality,
            onFormatResolved: onFormatResolved,
            renderer: renderer
        )
    }

    /// Performs a silent quick save without a dialog to the default directory explicitly authorized via NSOpenPanel.
    func quickSaveAsync(_ image: CGImage, date: Date = Date()) async -> QuickSaveResult {
        await quickSaveAsync(initialFormat: imageSaveDefaultFormat(), date: date) { targetFormat in
            RenderedExportImage(image: image, format: targetFormat, isHDRPassthrough: false)
        }
    }

    private func imageSaveDefaultFormat() -> ImageExportFormat {
        let format = savePreferencesStore.load().defaultFormat
        return ImageExportFormat.isSupported(format) ? format : .png
    }

    /// Format-first silent quick save: target URL extension and encoding format both come from `initialFormat`
    /// (unless `initialFormat` itself is unsupported, which falls back to PNG consistently).
    func quickSaveAsync(
        initialFormat: ImageExportFormat,
        date: Date = Date(),
        renderer: @escaping DeferredExportRenderer
    ) async -> QuickSaveResult {
        guard !Task.isCancelled else { return .failed(L10n.tr("save.error.cancelled")) }
        let prefs = savePreferencesStore.load()
        let format = ImageExportFormat.isSupported(initialFormat) ? initialFormat : .png
        let quality = SavePreferences.clampedQuality(prefs.compressionQuality)
        // Render before waiting for the write slot so queued waiters never retain full-screen HDR snapshots.
        let rendered: RenderedExportImage
        do {
            rendered = try await Self.renderQuickSaveImage(renderer: renderer, format: format)
        } catch is CancellationError {
            return .failed(L10n.tr("save.error.cancelled"))
        } catch {
            return .failed(L10n.format("save.error.failedWithDetail", error.localizedDescription))
        }
        guard !Task.isCancelled else { return .failed(L10n.tr("save.error.cancelled")) }

        let acquiredSlot = await acquireQuickSaveSlot()
        guard acquiredSlot else { return .failed(L10n.tr("save.error.cancelled")) }
        defer { releaseQuickSaveSlot() }
        guard !Task.isCancelled else { return .failed(L10n.tr("save.error.cancelled")) }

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
            return await writeQuickSave(
                to: targetURL,
                format: format,
                quality: quality,
                rendered: rendered
            )
        }
    }

    private nonisolated static func renderQuickSaveImage(
        renderer: @escaping DeferredExportRenderer,
        format: ImageExportFormat
    ) async throws -> RenderedExportImage {
        let renderTask = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let result = try renderer(format)
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler {
            try await renderTask.value
        } onCancel: {
            renderTask.cancel()
        }
    }

    /// Writes silently only when auto-save is enabled and not explicitly skipped; otherwise returns nil.
    func autoSaveIfEnabledAsync(
        _ image: CGImage,
        skip: Bool = false,
        date: Date = Date()
    ) async -> QuickSaveResult? {
        guard !skip, savePreferencesStore.load().autoSaveEnabled else { return nil }
        return await quickSaveAsync(image, date: date)
    }

    /// Auto-save with its own independent format decision from an immutable export source snapshot.
    func autoSaveIfEnabledAsync(
        source: CaptureExportSourceSnapshot,
        skip: Bool = false,
        date: Date = Date()
    ) async -> QuickSaveResult? {
        let prefs = savePreferencesStore.load()
        guard !skip, prefs.autoSaveEnabled else { return nil }
        let initialFormat = source.initialSaveFormat(defaultFormat: prefs.defaultFormat)
        return await quickSaveAsync(initialFormat: initialFormat, date: date) { format in
            try source.render(destination: .autoSave, targetFormat: format)
        }
    }

    private func acquireQuickSaveSlot() async -> Bool {
        guard !Task.isCancelled else { return false }
        if !isQuickSaveInFlight {
            isQuickSaveInFlight = true
            return true
        }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                quickSaveWaiters[waiterID] = continuation
                quickSaveWaiterOrder.append(waiterID)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let continuation = quickSaveWaiters.removeValue(forKey: waiterID) else { return }
                quickSaveWaiterOrder.removeAll { $0 == waiterID }
                continuation.resume(returning: false)
            }
        }
    }

    private func releaseQuickSaveSlot() {
        while !quickSaveWaiterOrder.isEmpty {
            let nextID = quickSaveWaiterOrder.removeFirst()
            guard let continuation = quickSaveWaiters.removeValue(forKey: nextID) else { continue }
            continuation.resume(returning: true)
            return
        }
        isQuickSaveInFlight = false
    }

    private nonisolated static func writeRenderedImage(
        _ rendered: RenderedExportImage,
        to url: URL,
        format: ImageExportFormat,
        quality: Double,
        beforeCommit: (() throws -> Void)? = nil
    ) throws {
        if rendered.isHDRPassthrough {
            try ImageExportEncoder.writeHDRHEIC(rendered.image, to: url, quality: quality, beforeCommit: beforeCommit)
        } else {
            try ImageExportEncoder.writeImage(
                rendered.image,
                to: url,
                format: format,
                quality: quality,
                beforeCommit: beforeCommit
            )
        }
    }

    private func writeQuickSave(
        to url: URL,
        format: ImageExportFormat,
        quality: Double,
        rendered: RenderedExportImage
    ) async -> QuickSaveResult {
        do {
            try Task.checkCancellation()
            if let writer = quickSaveWriter {
                try await writer(rendered.image, url)
            } else {
                let writeTask = Task.detached(priority: .userInitiated) {
                    try PerformanceSignpost.measure("QuickSaveImage") {
                        try Task.checkCancellation()
                        try Self.writeRenderedImage(rendered, to: url, format: format, quality: quality)
                    }
                }
                try await withTaskCancellationHandler {
                    try await writeTask.value
                } onCancel: {
                    writeTask.cancel()
                }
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
        preferredFormat: ImageExportFormat,
        quality: Double,
        onFormatResolved: (@MainActor (ImageExportFormat) -> Void)? = nil,
        renderer: @escaping DeferredExportRenderer
    ) async -> ImageSaveResult {
        guard pendingSave == nil else {
            return .failed(L10n.tr("save.error.panelBusy"))
        }
        let target = await selectSaveTarget(preferredFormat: preferredFormat)
        guard let target else { return .cancelled }
        defer { target.scopedDirectory?.stopAccessingSecurityScopedResource() }
        onFormatResolved?(target.format)

        do {
            try Task.checkCancellation()
            // Write only to the authorized URL returned by NSSavePanel to avoid bypassing overwrite confirmation or
            // losing Powerbox authorization after changing the extension.
            let url = target.url
            let format = target.format
            let writeTask = Task.detached(priority: .userInitiated) {
                try PerformanceSignpost.measure("SavePNG") {
                    try Task.checkCancellation()
                    let rendered = try renderer(format)
                    try Task.checkCancellation()
                    try Self.writeRenderedImage(
                        rendered,
                        to: url,
                        format: format,
                        quality: quality,
                        beforeCommit: { try Task.checkCancellation() }
                    )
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
}
