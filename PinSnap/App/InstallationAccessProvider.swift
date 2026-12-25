import AppKit

@MainActor
final class InstallationScopeLease {
    let directoryURL: URL
    private var scopeURL: URL?
    private let onRelease: (() -> Void)?
    private(set) var isReleased = false

    init(directoryURL: URL, scopeURL: URL? = nil, onRelease: (() -> Void)? = nil) {
        self.directoryURL = directoryURL
        self.scopeURL = scopeURL
        self.onRelease = onRelease
    }

    func release() {
        guard !isReleased else { return }
        isReleased = true
        scopeURL?.stopAccessingSecurityScopedResource()
        scopeURL = nil
        onRelease?()
    }
}

@MainActor
protocol DirectoryAccessProviding: AnyObject {
    func acquireAccess(for targetAppURL: URL) async throws -> InstallationScopeLease
}

@MainActor
protocol DirectoryPanelActivationControlling: AnyObject {
    func activateForDirectoryPanel() -> NSApplication.ActivationPolicy?
    func restoreAfterDirectoryPanel(previousPolicy: NSApplication.ActivationPolicy?)
}

@MainActor
private final class DefaultPanelActivation: DirectoryPanelActivationControlling {
    func activateForDirectoryPanel() -> NSApplication.ActivationPolicy? {
        let current = NSApp.activationPolicy()
        let previousPolicy = current == .regular ? nil : current
        if previousPolicy != nil { NSApp.setActivationPolicy(.regular) }
        NSApp.activate()
        return previousPolicy
    }

    func restoreAfterDirectoryPanel(previousPolicy: NSApplication.ActivationPolicy?) {
        guard let previousPolicy else { return }
        NSApp.setActivationPolicy(previousPolicy)
    }
}

@MainActor
private final class PendingDirectoryPanel {
    let panel: NSOpenPanel
    let previousActivationPolicy: NSApplication.ActivationPolicy?
    var continuation: CheckedContinuation<URL?, Never>?
    var isCompleted = false

    init(panel: NSOpenPanel, previousActivationPolicy: NSApplication.ActivationPolicy?) {
        self.panel = panel
        self.previousActivationPolicy = previousActivationPolicy
    }
}

/// Obtains directory security scope through a cancellable NSOpenPanel and reuses authorization via a bookmark.
@MainActor
final class InstallationAccessProvider: DirectoryAccessProviding {
    private static let bookmarkKey = "update.installDirectoryBookmark"
    private let defaults: UserDefaults
    private let defaultActivationController = DefaultPanelActivation()
    var activationController: DirectoryPanelActivationControlling?
    private let writableDirectoryOverride: (@MainActor (URL) -> Bool)?
    private var pendingPanel: PendingDirectoryPanel?

    /// Test-injectable panel chooser; does not modify the real NSApp activation policy unless activationController is
    /// injected.
    var panelRunner: (@MainActor (NSOpenPanel, @escaping (URL?) -> Void) -> Void)?

    var hasPendingPanel: Bool { pendingPanel != nil }

    init(
        defaults: UserDefaults = .standard,
        activationController: DirectoryPanelActivationControlling? = nil,
        writableDirectoryOverride: (@MainActor (URL) -> Bool)? = nil
    ) {
        self.defaults = defaults
        self.activationController = activationController
        self.writableDirectoryOverride = writableDirectoryOverride
    }

    func acquireAccess(for targetAppURL: URL) async throws -> InstallationScopeLease {
        let parentDirectory = targetAppURL.standardizedFileURL.deletingLastPathComponent()
        if canWriteDirectory(parentDirectory) {
            return InstallationScopeLease(directoryURL: parentDirectory)
        }
        if let restored = restoreInstallationBookmark(for: parentDirectory) {
            return InstallationScopeLease(directoryURL: parentDirectory, scopeURL: restored)
        }

        let selectedURL = try await selectDirectoryPanel(parentDirectory: parentDirectory)
        guard let selectedURL else {
            try Task.checkCancellation()
            throw UpdateInstallError.destinationNotWritable
        }
        try Task.checkCancellation()
        guard sameDirectory(selectedURL, parentDirectory),
              selectedURL.startAccessingSecurityScopedResource()
        else { throw UpdateInstallError.destinationNotWritable }
        guard !Task.isCancelled, canWriteDirectory(parentDirectory) else {
            selectedURL.stopAccessingSecurityScopedResource()
            if Task.isCancelled { throw CancellationError() }
            throw UpdateInstallError.destinationNotWritable
        }
        saveInstallationBookmark(for: selectedURL)
        return InstallationScopeLease(directoryURL: parentDirectory, scopeURL: selectedURL)
    }

    private func selectDirectoryPanel(parentDirectory: URL) async throws -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = parentDirectory
        panel.title = L10n.tr("update.access.panelTitle")
        panel.message = L10n.tr("update.access.panelMessage")
        panel.prompt = L10n.tr("update.access.panelPrompt")

        let previousPolicy = activateForPanelIfNeeded()
        let request = PendingDirectoryPanel(panel: panel, previousActivationPolicy: previousPolicy)
        pendingPanel = request

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                request.continuation = continuation
                if Task.isCancelled {
                    completePanel(request, selectedURL: nil, closePanel: true)
                    return
                }
                if let panelRunner {
                    panelRunner(panel) { [weak self, weak request] url in
                        Task { @MainActor [weak request] in
                            guard let self, let request else { return }
                            self.completePanel(request, selectedURL: url, closePanel: false)
                        }
                    }
                } else {
                    panel.begin { [weak self, weak panel, weak request] response in
                        Task { @MainActor [weak self, weak panel, weak request] in
                            guard let self, let request else { return }
                            let selected = response == .OK ? panel?.url : nil
                            completePanel(request, selectedURL: selected, closePanel: false)
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self, weak request] in
                guard let self, let request else { return }
                completePanel(request, selectedURL: nil, closePanel: true)
            }
        }
    }

    private func completePanel(
        _ request: PendingDirectoryPanel,
        selectedURL: URL?,
        closePanel: Bool
    ) {
        guard pendingPanel === request, !request.isCompleted else { return }
        request.isCompleted = true
        pendingPanel = nil
        let continuation = request.continuation
        request.continuation = nil
        if closePanel { request.panel.close() }
        let controller = activationController ?? (panelRunner == nil ? defaultActivationController : nil)
        controller?.restoreAfterDirectoryPanel(previousPolicy: request.previousActivationPolicy)
        continuation?.resume(returning: selectedURL)
    }

    private func restoreInstallationBookmark(for directory: URL) -> URL? {
        guard let data = defaults.data(forKey: Self.bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ), sameDirectory(url, directory), url.startAccessingSecurityScopedResource()
        else { return nil }
        if canWriteDirectory(directory) {
            if isStale { saveInstallationBookmark(for: url) }
            return url
        }
        url.stopAccessingSecurityScopedResource()
        defaults.removeObject(forKey: Self.bookmarkKey)
        return nil
    }

    private func saveInstallationBookmark(for directoryURL: URL) {
        guard let bookmark = try? directoryURL.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        defaults.set(bookmark, forKey: Self.bookmarkKey)
    }

    private func activateForPanelIfNeeded() -> NSApplication.ActivationPolicy? {
        if let activationController { return activationController.activateForDirectoryPanel() }
        guard panelRunner == nil else { return nil }
        return defaultActivationController.activateForDirectoryPanel()
    }

    private func canWriteDirectory(_ directory: URL) -> Bool {
        if let writableDirectoryOverride { return writableDirectoryOverride(directory) }
        return nativeWritableDirectory(directory)
    }

    private nonisolated func nativeWritableDirectory(_ directory: URL) -> Bool {
        let probe = directory.appendingPathComponent(".PinSnapAccess-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: false)
            try FileManager.default.removeItem(at: probe)
            return true
        } catch {
            try? FileManager.default.removeItem(at: probe)
            return false
        }
    }

    private func sameDirectory(_ first: URL, _ second: URL) -> Bool {
        if first.standardizedFileURL.path == second.standardizedFileURL.path { return true }
        return first.resolvingSymlinksInPath().standardizedFileURL.path
            == second.resolvingSymlinksInPath().standardizedFileURL.path
    }
}
