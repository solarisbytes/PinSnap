import AppKit

extension ImageSaveService {
    private static let lastDirectoryBookmarkKey = "save.lastDirectoryBookmark"

    func cancelActiveSave() {
        guard let pending = pendingSave else { return }
        completePendingSave(pending, selectedURL: nil)
        if NSApp.modalWindow === pending.panel {
            NSApp.abortModal()
        }
        pending.panel.close()
    }

    func selectSaveTarget(preferredFormat: ImageExportFormat) async -> SaveTarget? {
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
        // Without temporarily switching an LSUIElement(.accessory) app to .regular for an out-of-process NSSavePanel,
        // the first click on Save may lose focus handling. When panelRunner is injected in tests, the activation
        // policy is not changed by default.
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

    func saveLastDirectoryBookmark(for directoryURL: URL) {
        if let bookmark = try? directoryURL.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            defaults.set(bookmark, forKey: Self.lastDirectoryBookmarkKey)
        }
    }
}
