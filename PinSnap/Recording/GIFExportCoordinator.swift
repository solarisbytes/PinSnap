import AppKit
import UniformTypeIdentifiers

@MainActor
final class GIFExportCoordinator {
    typealias ExportHandler = @Sendable (
        URL,
        URL,
        GIFExportOptions,
        @escaping @Sendable (Double) -> Void
    ) async throws -> GIFExportResult

    private enum Flow {
        case lastRecording(URL)
        case chooseVideo
    }

    @MainActor
    private final class PendingPanel {
        let panel: NSSavePanel
        var continuation: CheckedContinuation<URL?, Never>?
        var isCompleted = false

        init(panel: NSSavePanel) {
            self.panel = panel
        }

        func complete(_ url: URL?) {
            guard !isCompleted, let continuation else { return }
            isCompleted = true
            self.continuation = nil
            continuation.resume(returning: url)
        }
    }

    private let defaultActivationController = NSAppActivationPolicyController()
    private let stagingDirectoryURL: URL
    private let progressWindowFactory: @MainActor () -> GIFExportProgressPresenting
    private var task: Task<Void, Never>?
    private var pendingPanel: PendingPanel?
    private var progressWindow: GIFExportProgressPresenting?
    private var previousActivationPolicy: NSApplication.ActivationPolicy?
    private var presentationActive = false
    private var isTerminating = false
    private var generation: UInt64 = 0
    private(set) var isExporting = false

    var isRecordingActiveProvider: () -> Bool = { false }
    var sourceAccessProvider: (URL) -> (() -> Void)? = { url in
        if url.startAccessingSecurityScopedResource() {
            return { url.stopAccessingSecurityScopedResource() }
        }
        return FileManager.default.isReadableFile(atPath: url.path) ? {} : nil
    }

    var sourceDurationProvider: (URL) async throws -> TimeInterval = GIFExportEncoder.sourceDuration
    var intervalResolver: @MainActor (TimeInterval) async -> GIFExportOptions? = { sourceDuration in
        await GIFExportIntervalAlert.resolve(sourceDuration: sourceDuration)
    }

    var intervalCanceller: () -> Void = { GIFExportIntervalAlert.cancelActive() }

    var exportHandler: ExportHandler
    var panelRunner: (@MainActor (NSSavePanel, @escaping (URL?) -> Void) -> Void)?
    var activationController: SavePanelActivationControlling?
    var onStateChanged: (() -> Void)?
    var onStatusMessage: ((String) -> Void)?
    var onError: ((_ title: String, _ message: String) -> Void)?

    private(set) var lastExportedURL: URL?

    init(
        stagingDirectoryURL: URL? = nil,
        exportHandler: ExportHandler? = nil,
        progressWindowFactory: @escaping @MainActor () -> GIFExportProgressPresenting = {
            GIFExportProgressWindow()
        }
    ) {
        self.stagingDirectoryURL = stagingDirectoryURL
            ?? (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("GIFExports", isDirectory: true)
        self.progressWindowFactory = progressWindowFactory
        let resolvedStagingDirectory = self.stagingDirectoryURL
        if let exportHandler {
            self.exportHandler = exportHandler
        } else {
            self.exportHandler = { sourceURL, destinationURL, options, progress in
                try await GIFExportEncoder.export(
                    from: sourceURL,
                    to: destinationURL,
                    options: options,
                    stagingDirectoryURL: resolvedStagingDirectory,
                    progress: progress
                )
            }
        }
    }

    func cleanOrphanPartials() {
        _ = try? GIFExportFileLifecycle.makeStagingDirectory(stagingDirectoryURL)
        GIFExportFileLifecycle.cleanOrphanPartials(in: stagingDirectoryURL)
    }

    func exportLastRecording(from sourceURL: URL) {
        begin(flow: .lastRecording(sourceURL))
    }

    func chooseVideoAndExport() {
        begin(flow: .chooseVideo)
    }

    func cancelExport() {
        guard isExporting else { return }
        intervalCanceller()
        task?.cancel()
        cancelPendingPanel()
        dismissProgressWindow()
    }

    func handleApplicationTermination() {
        isTerminating = true
        cancelExport()
    }

    func waitForCurrentExport() async {
        await task?.value
    }

    private func begin(flow: Flow) {
        let isRecordingActive = isRecordingActiveProvider()
        guard !isExporting, !isRecordingActive else {
            if isRecordingActive { onStatusMessage?(L10n.tr("gif.status.recordingActive")) }
            return
        }
        generation &+= 1
        isExporting = true
        isTerminating = false
        onStateChanged?()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await run(flow: flow)
        }
    }

    private func run(flow: Flow) async {
        activatePresentationIfNeeded()
        defer { finishOperation() }

        do {
            guard let sourceURL = try await resolveSourceURL(flow: flow),
                  let options = try await resolveOptions(for: sourceURL),
                  let destinationURL = await selectDestinationURL(sourceURL: sourceURL) else { return }
            guard let releaseSource = sourceAccessProvider(sourceURL) else {
                throw GIFExportError.sourceAccessDenied
            }
            defer { releaseSource() }
            try Task.checkCancellation()
            let destinationStarted = destinationURL.startAccessingSecurityScopedResource()
            defer { if destinationStarted { destinationURL.stopAccessingSecurityScopedResource() } }

            try await runConversion(sourceURL: sourceURL, destinationURL: destinationURL, options: options)
        } catch is CancellationError {
            if !isTerminating { onStatusMessage?(L10n.tr("gif.status.cancelled")) }
        } catch {
            handleExportFailure(error)
        }
    }

    private func resolveSourceURL(flow: Flow) async throws -> URL? {
        try Task.checkCancellation()
        switch flow {
        case let .lastRecording(url):
            return url
        case .chooseVideo:
            return await selectSourceVideoURL()
        }
    }

    private func resolveOptions(for sourceURL: URL) async throws -> GIFExportOptions? {
        let sourceDuration: TimeInterval
        do {
            guard let releaseSource = sourceAccessProvider(sourceURL) else {
                throw GIFExportError.sourceAccessDenied
            }
            defer { releaseSource() }
            try Task.checkCancellation()
            sourceDuration = try await sourceDurationProvider(sourceURL)
            try Task.checkCancellation()
        }
        guard sourceDuration > GIFExportOptions.maximumDuration else {
            return GIFExportOptions(duration: sourceDuration)
        }
        return await intervalResolver(sourceDuration)
    }

    private func runConversion(
        sourceURL: URL,
        destinationURL: URL,
        options: GIFExportOptions
    ) async throws {
        let presenter = progressWindowFactory()
        presenter.onCancel = { [weak self] in self?.cancelExport() }
        progressWindow = presenter
        presenter.show()

        let exportGeneration = generation
        let result = try await exportHandler(sourceURL, destinationURL, options) { [weak self] value in
            Task { @MainActor [weak self] in
                guard let self, generation == exportGeneration, progressWindow != nil else { return }
                progressWindow?.update(progress: value)
            }
        }
        lastExportedURL = result.url
        onStatusMessage?(L10n.format("gif.status.saved", result.url.lastPathComponent))
    }

    private func handleExportFailure(_ error: Error) {
        guard !Task.isCancelled, !isTerminating else {
            if !isTerminating { onStatusMessage?(L10n.tr("gif.status.cancelled")) }
            return
        }
        dismissProgressWindow()
        onError?(L10n.tr("gif.error.title"), error.localizedDescription)
    }

    private func finishOperation() {
        task = nil
        pendingPanel = nil
        dismissProgressWindow()
        isExporting = false
        restorePresentationIfNeeded()
        onStateChanged?()
    }

    private func dismissProgressWindow() {
        progressWindow?.onCancel = nil
        progressWindow?.close()
        progressWindow = nil
    }

    private func activatePresentationIfNeeded() {
        let hasCustomPanels = panelRunner != nil
        guard activationController != nil || !hasCustomPanels else { return }
        let controller = activationController ?? defaultActivationController
        previousActivationPolicy = controller.activateForSavePanel()
        presentationActive = true
    }

    private func restorePresentationIfNeeded() {
        guard presentationActive else { return }
        presentationActive = false
        let controller = activationController ?? (panelRunner == nil ? defaultActivationController : nil)
        controller?.restoreAfterSavePanel(previousPolicy: previousActivationPolicy)
        previousActivationPolicy = nil
    }

    private func selectSourceVideoURL() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.mpeg4Movie]
        panel.allowsOtherFileTypes = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = L10n.tr("gif.panel.openTitle")
        panel.prompt = L10n.tr("gif.panel.openPrompt")
        return await present(panel: panel)
    }

    private func selectDestinationURL(sourceURL: URL) async -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.gif]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = sourceURL.deletingPathExtension().lastPathComponent + ".gif"
        panel.title = L10n.tr("gif.panel.saveTitle")
        panel.prompt = L10n.tr("gif.panel.savePrompt")
        panel.message = L10n.tr("gif.panel.optionsSummary")
        return await present(panel: panel)
    }

    private func present(panel: NSSavePanel) async -> URL? {
        guard pendingPanel == nil, !Task.isCancelled else { return nil }
        let pending = PendingPanel(panel: panel)
        pendingPanel = pending
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending.continuation = continuation
                if Task.isCancelled {
                    completePanel(pending, url: nil)
                    return
                }
                let completion: @MainActor (URL?) -> Void = { [weak self, weak pending] url in
                    guard let self, let pending else { return }
                    completePanel(pending, url: url)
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
                self?.cancelPendingPanel()
            }
        }
    }

    private func cancelPendingPanel() {
        guard let pending = pendingPanel else { return }
        pendingPanel = nil
        pending.complete(nil)
        pending.panel.close()
    }

    private func completePanel(_ pending: PendingPanel, url: URL?) {
        guard pendingPanel === pending, !pending.isCompleted else { return }
        pendingPanel = nil
        pending.complete(url)
    }
}
