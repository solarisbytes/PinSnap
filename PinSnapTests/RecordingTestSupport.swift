import AppKit
import CoreMedia
import Foundation
@testable import PinSnap

enum RecordingTestError: Error {
    case failed
}

enum TestSampleBufferFactory {
    static func make(pts: CMTime = CMTime(value: 1, timescale: 30)) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: nil,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else { throw RecordingTestError.failed }
        return sampleBuffer
    }
}

/// Thread-safe fake source. Gate support models slow SCStream setup finishing AFTER user Stop/Cancel.
final class FakeScreenStreamSource: ScreenStreamProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var startCountValue = 0
    private var stopCountValue = 0
    private var handlersValue: RecordingStreamHandlers?
    private var gateContinuation: CheckedContinuation<Void, Never>?
    private var releasedGate = false
    private var startErrorValue: Error?
    private var updatedExclusionsValue: [Int] = []
    var gatesStart = false

    init(startError: Error? = nil) {
        startErrorValue = startError
    }

    var startCount: Int { lock.withLock { startCountValue } }
    var stopCount: Int { lock.withLock { stopCountValue } }
    var handlers: RecordingStreamHandlers? { lock.withLock { handlersValue } }
    var updatedExclusions: [Int] { lock.withLock { updatedExclusionsValue } }
    var startError: Error? {
        get { lock.withLock { startErrorValue } }
        set { lock.withLock { startErrorValue = newValue } }
    }

    func start(handlers: RecordingStreamHandlers) async throws {
        let shouldGate: Bool = lock.withLock {
            startCountValue += 1
            handlersValue = handlers
            return gatesStart && !releasedGate
        }
        if shouldGate {
            await withCheckedContinuation { continuation in
                let resumeNow: Bool = lock.withLock {
                    if releasedGate { return true }
                    gateContinuation = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }
        if let error = startError { throw error }
    }

    func releaseGate() {
        let continuation: CheckedContinuation<Void, Never>? = lock.withLock {
            releasedGate = true
            let current = gateContinuation
            gateContinuation = nil
            return current
        }
        continuation?.resume()
    }

    func stop() {
        lock.withLock { stopCountValue += 1 }
    }

    func updateExcludedWindowNumbers(_ numbers: [Int]) {
        lock.withLock { updatedExclusionsValue = numbers }
    }

    func emitFrame(pts: CMTime = CMTime(value: 1, timescale: 30), status: RecordingFrameStatus = .complete) throws {
        let sample = try TestSampleBufferFactory.make(pts: pts)
        guard let handlers else { return }
        handlers.onSampleBuffer(sample, status)
    }

    func emitStopped(_ reason: RecordingInterruptionReason) {
        handlers?.onStopped(reason)
    }
}

final class FakeVideoWriter: VideoWriting, @unchecked Sendable {
    enum FinishMode {
        case immediate
        case manual
        case never
    }

    private let lock = NSLock()
    private let callbacks: VideoWriterCallbacks
    private let mode: FinishMode
    private var appendedValue = 0
    private var didFireFirstFrame = false
    private var finishCountValue = 0
    private var cancelCountValue = 0
    private var pendingFinishes: [@Sendable (Result<VideoWriterSummary, Error>) -> Void] = []
    private(set) var lastSummary: VideoWriterSummary?

    init(callbacks: VideoWriterCallbacks, mode: FinishMode = .immediate) {
        self.callbacks = callbacks
        self.mode = mode
    }

    var appendedFrameCount: Int { lock.withLock { appendedValue } }
    var finishCallCount: Int { lock.withLock { finishCountValue } }
    var cancelCallCount: Int { lock.withLock { cancelCountValue } }

    func append(sampleBuffer _: CMSampleBuffer, status: RecordingFrameStatus) {
        guard status == .complete else { return }
        let isFirst: Bool = lock.withLock {
            appendedValue += 1
            guard !didFireFirstFrame else { return false }
            didFireFirstFrame = true
            return true
        }
        if isFirst { callbacks.onFirstFrameAppended() }
    }

    func simulateFailure() {
        callbacks.onFailure(RecordingTestError.failed)
    }

    func finish(completion: @escaping @Sendable (Result<VideoWriterSummary, Error>) -> Void) {
        let mode = lock.withLock {
            finishCountValue += 1
            return self.mode
        }
        switch mode {
        case .immediate:
            completion(.success(summary()))
        case .manual:
            lock.withLock { pendingFinishes.append(completion) }
        case .never:
            break
        }
    }

    func cancel() {
        lock.withLock { cancelCountValue += 1 }
    }

    func currentSummary() async -> VideoWriterSummary { summary() }

    private func summary() -> VideoWriterSummary {
        lock.withLock {
            lastSummary ?? VideoWriterSummary(
                appendedFrameCount: appendedValue,
                droppedFrameCount: 0,
                durationSeconds: 4
            )
        }
    }
}

@MainActor
final class FakeRecordingHUD: RecordingHUDControlling {
    var windowNumbers: [Int] = [70001, 70002]
    private(set) var showCount = 0
    private(set) var dismissCount = 0
    private(set) var surfaceCount = 0
    private(set) var isShown = false
    private(set) var lastElapsed: TimeInterval = -1
    private(set) var lastWarning = false
    private(set) var lastPreparing = false
    private var onStop: (@MainActor () -> Void)?
    private var onCancel: (@MainActor () -> Void)?

    func show(
        regionGlobalRect _: CGRect,
        visibleFrame _: CGRect,
        onStop: @escaping @MainActor () -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        showCount += 1
        isShown = true
        self.onStop = onStop
        self.onCancel = onCancel
    }

    func update(elapsed: TimeInterval, isWarning: Bool, isPreparing: Bool) {
        lastElapsed = elapsed
        lastWarning = isWarning
        lastPreparing = isPreparing
    }

    func surface() { surfaceCount += 1 }

    func dismiss() {
        isShown = false
        dismissCount += 1
    }

    func clickStop() { onStop?() }
    func clickCancel() { onCancel?() }
}

@MainActor
final class FakeSavePanelActivationController: SavePanelActivationControlling {
    var simulatedPolicy: NSApplication.ActivationPolicy = .accessory
    private(set) var activateCount = 0
    private(set) var restoreCount = 0
    private(set) var lastRestoredPreviousPolicy: NSApplication.ActivationPolicy?

    func activateForSavePanel() -> NSApplication.ActivationPolicy? {
        activateCount += 1
        let previous = simulatedPolicy
        simulatedPolicy = .regular
        return previous
    }

    func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?) {
        restoreCount += 1
        lastRestoredPreviousPolicy = previousPolicy
        simulatedPolicy = previousPolicy ?? .accessory
    }
}

final class RecordingDiskProviderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var diskValue: Int64?
    private var sizeValue: Int64?

    init(disk: Int64? = 4_000_000_000, size: Int64? = nil) {
        diskValue = disk
        sizeValue = size
    }

    var disk: Int64? {
        get { lock.withLock { diskValue } }
        set { lock.withLock { diskValue = newValue } }
    }

    var size: Int64? {
        get { lock.withLock { sizeValue } }
        set { lock.withLock { sizeValue = newValue } }
    }
}

final class AccessCountBox {
    var started = 0
    var stopped = 0
}

@MainActor
final class RecordingCoordinatorFixture {
    let rootURL: URL
    let stagingDirectory: URL
    let destinationDirectory: URL
    let suiteName: String
    let defaults: UserDefaults
    let preferencesStore: RecordingPreferencesStore
    let savePreferencesStore: SavePreferencesStore
    let diskBox = RecordingDiskProviderBox()
    let accessCounts = AccessCountBox()

    var sources: [FakeScreenStreamSource] = []
    var writers: [FakeVideoWriter] = []
    var huds: [FakeRecordingHUD] = []
    var writerMode: FakeVideoWriter.FinishMode = .immediate
    var budget: RecordingBudget = .default
    var specs: [RecordingStreamSpec] = []
    var now: TimeInterval = 1000
    var permissionGranted = true
    var scrollActive = false
    var extraExclusions: [Int] = [555]
    var permissionDeniedCount = 0
    var errors: [String] = []
    var statuses: [String] = []
    var stateChanges = 0
    var writerFactoryCount = 0
    var sourceFactoryCount = 0
    var sourceStartError: Error?

    init(configureBookmark: Bool = true) throws {
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapRecordTests-\(UUID().uuidString)", isDirectory: true)
        stagingDirectory = rootURL.appendingPathComponent("Staging", isDirectory: true)
        destinationDirectory = rootURL.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        suiteName = "PinSnapTests.Recording.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { throw RecordingTestError.failed }
        self.defaults = defaults
        preferencesStore = RecordingPreferencesStore(defaults: defaults)
        let bookmarkData = Data("test-bookmark".utf8)
        if configureBookmark { defaults.set(bookmarkData, forKey: "save.defaultDirectoryBookmark") }
        let accessCounts = accessCounts
        let destination = destinationDirectory
        savePreferencesStore = SavePreferencesStore(
            defaults: defaults,
            bookmarkCreator: { _ in bookmarkData },
            bookmarkResolver: { _ in (destination, false) },
            accessStarter: { _ in
                accessCounts.started += 1
                return true
            },
            accessStopper: { _ in accessCounts.stopped += 1 }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: rootURL)
    }

    func makeRequest(
        localRect: CGRect = CGRect(x: 20, y: 30, width: 200.5, height: 101.3)
    ) -> RecordScreenRequest {
        RecordScreenRequest(
            displayID: 42,
            screenFrame: CGRect(x: -1440, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: -1440, y: 0, width: 1440, height: 860),
            localSelectionRect: localRect,
            globalSelectionRect: CGRect(
                x: -1440 + localRect.minX,
                y: localRect.minY,
                width: localRect.width,
                height: localRect.height
            ),
            screenPixelSize: CGSize(width: 2880, height: 1800),
            overlayWindowNumbers: [9001, 9002]
        )
    }

    func makeCoordinator() -> RecordingCoordinator {
        let coordinator = RecordingCoordinator(
            preferencesStore: preferencesStore,
            savePreferencesStore: savePreferencesStore,
            stagingDirectoryURL: stagingDirectory,
            budget: budget,
            isPermissionGrantedProvider: { [weak self] in self?.permissionGranted ?? false },
            isScrollCaptureActiveProvider: { [weak self] in self?.scrollActive ?? false },
            availableDiskBytesProvider: { [diskBox] _ in diskBox.disk },
            fileSizeProvider: { [diskBox] url in
                diskBox.size ?? ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?
                    .int64Value
            },
            sourceFactory: { [weak self] spec in
                guard let self else { return FakeScreenStreamSource() }
                sourceFactoryCount += 1
                specs.append(spec)
                let source = FakeScreenStreamSource(startError: sourceStartError)
                sources.append(source)
                return source
            },
            writerFactory: { [weak self] staging, _, _, callbacks in
                guard let self else { return nil }
                writerFactoryCount += 1
                let writer = FakeVideoWriter(callbacks: callbacks, mode: writerMode)
                writers.append(writer)
                try? Data("partial-video".utf8).write(to: staging, options: .atomic)
                return writer
            },
            hudFactory: { [weak self] in
                let hud = FakeRecordingHUD()
                self?.huds.append(hud)
                return hud
            },
            clock: { [weak self] in self?.now ?? 0 },
            automaticallySchedulesTimer: false
        )
        coordinator.extraExcludedWindowNumbersProvider = { [weak self] in self?.extraExclusions ?? [] }
        coordinator.onPermissionDenied = { [weak self] in self?.permissionDeniedCount += 1 }
        coordinator.onErrorMessage = { [weak self] in self?.errors.append($0) }
        coordinator.onStatusMessage = { [weak self] in self?.statuses.append($0) }
        coordinator.onStateChanged = { [weak self] in self?.stateChanges += 1 }
        return coordinator
    }
}
