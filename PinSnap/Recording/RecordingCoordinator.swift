import AppKit
import CoreGraphics
import OSLog

enum RecordingCompletionNotice: Equatable {
    case user
    case budget
    case systemStopped
    case warningInterruption
}

@MainActor
final class RecordingCoordinator {
    let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "Recording"
    )
    let preferencesStore: RecordingPreferencesStore
    let savePreferencesStore: SavePreferencesStore
    let stagingDirectoryURL: URL
    let baseBudget: RecordingBudget
    var isPermissionGrantedProvider: @MainActor () -> Bool
    var isScrollCaptureActiveProvider: @MainActor () -> Bool
    let availableDiskBytesProvider: @Sendable (URL) -> Int64?
    let fileSizeProvider: @Sendable (URL) -> Int64?
    let fileMover: @Sendable (URL, URL, Bool) throws -> Void
    let fileRemover: @Sendable (URL) -> Void
    let sourceFactory: @MainActor (RecordingStreamSpec) -> any ScreenStreamProviding
    let writerFactory: @MainActor (
        URL,
        RecordingGeometry,
        RecordingConfiguration,
        VideoWriterCallbacks
    ) -> (any VideoWriting)?
    let hudFactory: @MainActor () -> any RecordingHUDControlling
    let clock: @MainActor () -> TimeInterval
    let automaticallySchedulesTimer: Bool
    let defaultActivationController = NSAppActivationPolicyController()
    var activationController: SavePanelActivationControlling?
    var panelRunner: (@MainActor (NSSavePanel, @escaping (URL?) -> Void) -> Void)?

    var extraExcludedWindowNumbersProvider: (() -> [Int])?
    var onStateChanged: (() -> Void)?
    var onStatusMessage: ((String) -> Void)?
    var onErrorMessage: ((String) -> Void)?
    var onPermissionDenied: (() -> Void)?

    var machine = RecordingSessionMachine()
    var activeHUD: (any RecordingHUDControlling)?
    var lastSavedURL: URL?
    var activeSource: (any ScreenStreamProviding)?
    var activeWriter: (any VideoWriting)?
    var activeStagingURL: URL?
    var activeConfiguration: RecordingConfiguration?
    var budgetTimer: Timer?
    var recordingStartedClock: TimeInterval?
    var budgetWarningFired = false
    var budgetStopTriggered = false
    var zeroFrameInterruption: (reason: RecordingInterruptionReason, message: String)?
    var isTerminating = false
    var startSourceTask: Task<Void, Never>?
    var finishTask: Task<Void, Never>?
    var pendingPanel: PendingRecordingSavePanel?
    var terminationWaitTimeout: TimeInterval = 2.0
    var semaphoreWaiter: @Sendable (DispatchSemaphore, TimeInterval) -> Bool = { semaphore, timeout in
        semaphore.wait(timeout: .now() + timeout) == .success
    }

    var state: RecordingSessionState { machine.state }
    var isSessionActive: Bool {
        switch state {
        case .preparing, .recording, .stopping, .cancelling: true
        case .idle, .finished, .interrupted: false
        }
    }

    init(
        preferencesStore: RecordingPreferencesStore = RecordingPreferencesStore(),
        savePreferencesStore: SavePreferencesStore = SavePreferencesStore(),
        stagingDirectoryURL: URL? = nil,
        budget: RecordingBudget = .default,
        isPermissionGrantedProvider: (@MainActor () -> Bool)? = nil,
        isScrollCaptureActiveProvider: (@MainActor () -> Bool)? = nil,
        availableDiskBytesProvider: (@Sendable (URL) -> Int64?)? = nil,
        fileSizeProvider: (@Sendable (URL) -> Int64?)? = nil,
        fileMover: (@Sendable (URL, URL, Bool) throws -> Void)? = nil,
        fileRemover: (@Sendable (URL) -> Void)? = nil,
        sourceFactory: @escaping @MainActor (RecordingStreamSpec) -> any ScreenStreamProviding = {
            ScreenRecordingSource(spec: $0)
        },
        writerFactory: (
            @MainActor (URL, RecordingGeometry, RecordingConfiguration, VideoWriterCallbacks) -> (any VideoWriting)?
        )? = nil,
        hudFactory: @escaping @MainActor () -> any RecordingHUDControlling = { RecordingHUDController() },
        clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        automaticallySchedulesTimer: Bool = true
    ) {
        self.preferencesStore = preferencesStore
        self.savePreferencesStore = savePreferencesStore
        let defaultCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.stagingDirectoryURL = stagingDirectoryURL ?? defaultCaches.appendingPathComponent("Recordings")
        baseBudget = budget
        self.isPermissionGrantedProvider = isPermissionGrantedProvider ?? { CGPreflightScreenCaptureAccess() }
        self.isScrollCaptureActiveProvider = isScrollCaptureActiveProvider ?? { false }
        self.availableDiskBytesProvider = availableDiskBytesProvider ?? { url in
            (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage
        }
        self.fileSizeProvider = fileSizeProvider ?? { url in
            ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
        }
        self.fileMover = fileMover ?? { source, target, replace in
            try RecordingFileLifecycle.moveStagedFile(from: source, to: target, replacingExisting: replace)
        }
        self.fileRemover = fileRemover ?? { try? FileManager.default.removeItem(at: $0) }
        self.sourceFactory = sourceFactory
        self.writerFactory = writerFactory ?? { staging, geometry, config, callbacks in
            try? VideoAssetWriter(
                outputURL: staging,
                geometry: geometry,
                configuration: config,
                callbacks: callbacks
            )
        }
        self.hudFactory = hudFactory
        self.clock = clock
        self.automaticallySchedulesTimer = automaticallySchedulesTimer
    }

    func start(request: RecordScreenRequest) {
        guard !isSessionActive else {
            surfaceHUD()
            return
        }
        guard let prepared = prepareStartConfiguration(request: request) else { return }
        let (config, geometry) = prepared
        guard let generation = machine.beginPreparation() else { return }
        budgetWarningFired = false
        budgetStopTriggered = false
        recordingStartedClock = nil
        isTerminating = false
        activeConfiguration = config
        activeStagingURL = stagingDirectoryURL.appendingPathComponent("\(UUID().uuidString).partial.mp4")

        presentHUD(request: request)
        let writerCallbacks = makeWriterCallbacks(generation: generation)
        guard let stagingURL = activeStagingURL,
              let writer = writerFactory(stagingURL, geometry, config, writerCallbacks)
        else {
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.resetToIdle()
            onStateChanged?()
            onErrorMessage?(L10n.tr("record.error.writerFailed"))
            return
        }
        activeWriter = writer
        let spec = RecordingStreamSpec(
            displayID: request.displayID,
            geometry: geometry,
            configuration: config,
            excludedWindowNumbers: currentExcludedWindowNumbers(extra: request.overlayWindowNumbers),
            criticalExcludedWindowNumbers: (activeHUD?.windowNumbers ?? []).filter { $0 > 0 }
        )
        let source = sourceFactory(spec)
        activeSource = source
        startTimer()
        onStateChanged?()
        startSourceTask = Task { [weak self, source, writer] in
            await self?.launchSource(source: source, writer: writer, generation: generation)
        }
    }

    func stopRecording() {
        guard state == .preparing || state == .recording else { return }
        beginGracefulStop(notice: .user, generation: machine.generation)
    }

    func cancelRecording() {
        guard machine.requestCancel(generation: machine.generation) else { return }
        cleanupSessionResources(cancelWriter: true, deletePartial: true)
        machine.resetToIdle()
        onStateChanged?()
        onStatusMessage?(L10n.tr("record.status.cancelled"))
    }

    private func presentHUD(request: RecordScreenRequest) {
        let hud = hudFactory()
        activeHUD = hud
        hud.show(
            regionGlobalRect: request.globalSelectionRect,
            visibleFrame: request.visibleFrame,
            onStop: { [weak self] in self?.stopRecording() },
            onCancel: { [weak self] in self?.cancelRecording() }
        )
        hud.update(elapsed: 0, isWarning: false, isPreparing: true)
    }

    private func makeWriterCallbacks(generation: UInt64) -> VideoWriterCallbacks {
        VideoWriterCallbacks(
            onFirstFrameAppended: { [weak self] in
                Task { @MainActor [weak self] in self?.handleFirstFrameAppended(generation: generation) }
            },
            onDropWarning: { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onStatusMessage?(L10n.tr("record.status.highLoad"))
                }
            },
            onFailure: { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleWriterFailure(generation: generation) }
            }
        )
    }

    private func launchSource(
        source: any ScreenStreamProviding,
        writer: any VideoWriting,
        generation: UInt64
    ) async {
        let handlers = RecordingStreamHandlers(
            onSampleBuffer: { sampleBuffer, status in
                writer.append(sampleBuffer: sampleBuffer, status: status)
            },
            onStopped: { [weak self] reason in
                Task { @MainActor [weak self] in
                    self?.handleStreamStopped(reason, generation: generation)
                }
            }
        )
        do {
            try await source.start(handlers: handlers)
            guard machine.isCurrent(generation), state == .preparing || state == .recording else {
                source.stop()
                return
            }
        } catch {
            guard machine.isCurrent(generation), state == .preparing else {
                source.stop()
                return
            }
            handleSourceStartError(error, generation: generation)
        }
    }

    private func handleSourceStartError(_ error: Error, generation: UInt64) {
        let reason = ScreenRecordingStreamErrorMapper.interruptionReason(
            for: error,
            isPermissionGranted: isPermissionGrantedProvider()
        )
        if reason == .permissionRevoked {
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.markInterrupted(.permissionRevoked, generation: generation)
            onStateChanged?()
            onPermissionDenied?()
        } else {
            let mapped: RecordingInterruptionReason = (error as? ScreenCaptureError) == .displayNotFound
                ? .displayDisconnected
                : (reason == .systemStoppedStream ? .systemStoppedStream : .failed)
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.markInterrupted(mapped, generation: generation)
            onStateChanged?()
            if reason != .systemStoppedStream {
                onErrorMessage?(L10n.tr("record.error.streamFailed"))
            }
        }
    }

    private func handleFirstFrameAppended(generation: UInt64) {
        guard machine.isCurrent(generation), machine.markRecording(generation: generation) else { return }
        recordingStartedClock = clock()
        activeHUD?.update(elapsed: 0, isWarning: false, isPreparing: false)
        onStateChanged?()
    }

    private func handleWriterFailure(generation: UInt64) {
        guard machine.isCurrent(generation), state == .preparing || state == .recording else { return }
        cleanupSessionResources(cancelWriter: true, deletePartial: true)
        machine.markInterrupted(.writerFailed, generation: generation)
        onStateChanged?()
        onErrorMessage?(L10n.tr("record.error.writerFailed"))
    }
}
