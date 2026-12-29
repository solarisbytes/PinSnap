import CoreGraphics
import CoreMedia
import Foundation
import OSLog
import ScreenCaptureKit

struct RecordingStreamHandlers: Sendable {
    let onSampleBuffer: @Sendable (CMSampleBuffer, RecordingFrameStatus) -> Void
    let onStopped: @Sendable (RecordingInterruptionReason) -> Void
}

protocol ScreenStreamProviding: Sendable {
    func start(handlers: RecordingStreamHandlers) async throws
    func stop()
    func updateExcludedWindowNumbers(_ numbers: [Int])
}

struct RecordingStreamSpec: Sendable {
    let displayID: CGDirectDisplayID
    let geometry: RecordingGeometry
    let configuration: RecordingConfiguration
    let excludedWindowNumbers: [Int]
    var criticalExcludedWindowNumbers: [Int] = []

    func makeStreamConfiguration() -> SCStreamConfiguration {
        configuration.makeStreamConfiguration(geometry: geometry)
    }
}

enum ScreenRecordingStreamErrorMapper {
    static let systemStoppedStreamCode = -3821

    static func interruptionReason(for error: Error, isPermissionGranted: Bool) -> RecordingInterruptionReason {
        let nsError = error as NSError
        guard nsError.domain == SCStreamErrorDomain else { return .failed }
        if nsError.code == systemStoppedStreamCode { return .systemStoppedStream }
        if nsError.code == SCStreamError.userDeclined.rawValue {
            return .permissionRevoked
        }
        if nsError.code == SCStreamError.missingEntitlements.rawValue {
            return isPermissionGranted ? .failed : .permissionRevoked
        }
        if !isPermissionGranted { return .permissionRevoked }
        return .failed
    }

    static func mapFrameStatus(rawStatus: Int?, hasImageBuffer: Bool) -> RecordingFrameStatus? {
        guard let rawStatus, let status = SCFrameStatus(rawValue: rawStatus) else {
            return hasImageBuffer ? .complete : nil
        }
        switch status {
        case .complete:
            return hasImageBuffer ? .complete : .other
        case .idle:
            return .idle
        case .started:
            return .started
        case .blank:
            return .blank
        case .suspended:
            return .other
        case .stopped:
            return .stopped
        default:
            return .other
        }
    }
}

/// SCStream video-only source. Sample delivery is serialized on `sampleQueue`; mutable fields are protected by
/// `stateLock`, and deliberate stop invalidates generation before async stopCapture completes.
final class ScreenRecordingSource: NSObject, ScreenStreamProviding, @unchecked Sendable {
    static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "ScreenRecordingSource"
    )

    private let spec: RecordingStreamSpec
    private let sampleQueue: DispatchQueue
    private let permissionGrantedProvider: @Sendable () -> Bool
    private let stateLock = NSLock()
    private var stream: SCStream?
    private var isStopped = false
    private var generation: UInt64 = 0
    private var excludedWindowNumbers: Set<Int>
    private var criticalExcludedWindowNumbers: Set<Int>
    private var handlers: RecordingStreamHandlers?
    private var didDeliverTerminalStop = false
    private var filterUpdateTask: Task<Void, Never>?
    var filterRetrySleeper: @Sendable (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(for: .seconds(seconds))
    }

    var filterUpdateOperationOverride: (@Sendable () async -> Bool)?

    init(
        spec: RecordingStreamSpec,
        queueLabel: String = "io.github.solarisbytes.PinSnap.recordingStreamSamples",
        permissionGrantedProvider: @escaping @Sendable () -> Bool = { CGPreflightScreenCaptureAccess() }
    ) {
        self.spec = spec
        sampleQueue = DispatchQueue(label: queueLabel)
        self.permissionGrantedProvider = permissionGrantedProvider
        excludedWindowNumbers = Set(spec.excludedWindowNumbers.filter { $0 > 0 })
        criticalExcludedWindowNumbers = Set(spec.criticalExcludedWindowNumbers.filter { $0 > 0 })
        super.init()
    }

    deinit {
        stop()
    }

    static func matchingWindowCount(totalIDs: [UInt32], excludedWindowNumbers: Set<Int>) -> Int {
        totalIDs.filter { excludedWindowNumbers.contains(Int($0)) }.count
    }

    /// Stale closed window IDs are absent from onScreenWindowsOnly content and must not force retries; critical live
    /// HUD/border IDs absent from this snapshot still retry so late window-server registration is caught.
    static func isFilterExclusionSatisfied(
        contentWindowIDs: Set<Int>,
        matchedExcludedWindowIDs: Set<Int>,
        requestedExcludedWindowIDs: Set<Int>,
        criticalExcludedWindowIDs: Set<Int>
    ) -> Bool {
        guard criticalExcludedWindowIDs.isSubset(of: matchedExcludedWindowIDs) else { return false }
        let presentRequested = requestedExcludedWindowIDs.intersection(contentWindowIDs)
        return presentRequested.isSubset(of: matchedExcludedWindowIDs)
    }

    func start(handlers: RecordingStreamHandlers) async throws {
        let currentGeneration: UInt64 = stateLock.withLock {
            generation &+= 1
            isStopped = false
            didDeliverTerminalStop = false
            self.handlers = handlers
            return generation
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == spec.displayID }) else {
            throw ScreenCaptureError.displayNotFound
        }
        let excluded = currentExcludedSet()
        let windows = content.windows.filter { excluded.contains(Int($0.windowID)) }
        logExclusions(matched: windows.count, requested: excluded.count)
        let filter = SCContentFilter(display: display, excludingWindows: windows)
        let newStream = SCStream(
            filter: filter,
            configuration: spec.makeStreamConfiguration(),
            delegate: self
        )
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)

        let canAttach: Bool = stateLock.withLock {
            guard !isStopped, generation == currentGeneration else { return false }
            stream = newStream
            return true
        }
        guard canAttach else {
            try? newStream.removeStreamOutput(self, type: .screen)
            throw CancellationError()
        }

        try await newStream.startCapture()
        guard isActive(generation: currentGeneration, stream: newStream) else {
            try? await newStream.stopCapture()
            throw CancellationError()
        }
        let contentIDs = Set(content.windows.map { Int($0.windowID) })
        if !Self.isFilterExclusionSatisfied(
            contentWindowIDs: contentIDs,
            matchedExcludedWindowIDs: Set(windows.map { Int($0.windowID) }),
            requestedExcludedWindowIDs: excluded,
            criticalExcludedWindowIDs: currentCriticalExcludedSet()
        ) {
            scheduleFilterRefresh()
        }
    }

    func stop() {
        let detached: SCStream? = stateLock.withLock {
            guard !isStopped else { return nil }
            isStopped = true
            generation &+= 1
            filterUpdateTask?.cancel()
            filterUpdateTask = nil
            handlers = nil
            let current = stream
            stream = nil
            return current
        }
        guard let detached else { return }
        try? detached.removeStreamOutput(self, type: .screen)
        Task {
            try? await detached.stopCapture()
        }
    }

    func updateExcludedWindowNumbers(_ numbers: [Int]) {
        stateLock.withLock {
            excludedWindowNumbers = Set(numbers.filter { $0 > 0 })
        }
        scheduleFilterRefresh()
    }

    func scheduleFilterRefresh() {
        stateLock.withLock {
            filterUpdateTask?.cancel()
            filterUpdateTask = Task { [weak self] in
                await self?.runFilterRefreshLoop()
            }
        }
    }

    func runFilterRefreshLoop(maxAttempts: Int = 5) async {
        for attempt in 0 ..< maxAttempts {
            guard !Task.isCancelled else { return }
            do {
                try await filterRetrySleeper(Double(attempt + 1) * 0.04)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            let override: (@Sendable () async -> Bool)? = stateLock.withLock {
                filterUpdateOperationOverride
            }
            let matched: Bool = if let override {
                await override()
            } else {
                await applyContentFilterUpdate()
            }
            if matched { return }
        }
    }

    func currentFilterUpdateTask() -> Task<Void, Never>? {
        stateLock.withLock { filterUpdateTask }
    }

    func setHandlersForCallbackTesting(_ handlers: RecordingStreamHandlers?) {
        stateLock.withLock {
            isStopped = false
            didDeliverTerminalStop = false
            self.handlers = handlers
        }
    }

    private func currentExcludedSet() -> Set<Int> {
        stateLock.withLock { excludedWindowNumbers }
    }

    private func currentCriticalExcludedSet() -> Set<Int> {
        stateLock.withLock { criticalExcludedWindowNumbers.intersection(excludedWindowNumbers) }
    }

    private func isActive(generation expected: UInt64, stream expectedStream: SCStream) -> Bool {
        stateLock.withLock {
            !isStopped && generation == expected && stream === expectedStream
        }
    }

    private func applyContentFilterUpdate() async -> Bool {
        let currentStream: SCStream? = stateLock.withLock {
            isStopped ? nil : stream
        }
        guard let currentStream else { return true }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == spec.displayID }) else { return false }
            let excluded = currentExcludedSet()
            let windows = content.windows.filter { excluded.contains(Int($0.windowID)) }
            guard stateLock.withLock({ !isStopped && stream === currentStream }) else { return true }
            try await currentStream.updateContentFilter(
                SCContentFilter(display: display, excludingWindows: windows)
            )
            return Self.isFilterExclusionSatisfied(
                contentWindowIDs: Set(content.windows.map { Int($0.windowID) }),
                matchedExcludedWindowIDs: Set(windows.map { Int($0.windowID) }),
                requestedExcludedWindowIDs: excluded,
                criticalExcludedWindowIDs: currentCriticalExcludedSet()
            )
        } catch {
            Self.logger.debug("Recording filter refresh deferred: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func logExclusions(matched: Int, requested: Int) {
        Self.logger
            .info("Recording filter windows matched: \(matched, privacy: .public)/\(requested, privacy: .public)")
    }

    private func frameStatusValue(from sampleBuffer: CMSampleBuffer) -> Int? {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[CFString: Any]], let first = attachments.first else { return nil }
        return (first[SCStreamFrameInfo.status.rawValue as CFString] as? NSNumber)?.intValue
    }

    @objc
    nonisolated func stream(
        _: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen else { return }
        handleSampleBuffer(sampleBuffer)
    }

    nonisolated func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard stateLock.withLock({ !isStopped && handlers != nil }) else { return }
        let hasImage = CMSampleBufferGetImageBuffer(sampleBuffer) != nil
        guard let frameStatus = ScreenRecordingStreamErrorMapper.mapFrameStatus(
            rawStatus: frameStatusValue(from: sampleBuffer),
            hasImageBuffer: hasImage
        ) else { return }
        if frameStatus == .stopped {
            deliverTerminalStop(.systemStoppedStream)
            return
        }
        let activeHandlers: RecordingStreamHandlers? = stateLock.withLock {
            isStopped ? nil : handlers
        }
        activeHandlers?.onSampleBuffer(sampleBuffer, frameStatus)
    }

    nonisolated func handleStreamStopError(_ error: Error) {
        deliverTerminalStop(ScreenRecordingStreamErrorMapper.interruptionReason(
            for: error,
            isPermissionGranted: permissionGrantedProvider()
        ))
    }

    private nonisolated func deliverTerminalStop(_ reason: RecordingInterruptionReason) {
        let activeHandlers: RecordingStreamHandlers? = stateLock.withLock {
            guard !isStopped, !didDeliverTerminalStop else { return nil }
            didDeliverTerminalStop = true
            let current = handlers
            handlers = nil
            return current
        }
        guard let activeHandlers else { return }
        Self.logger.info("Recording stream stopped with reason: \(String(describing: reason), privacy: .public)")
        activeHandlers.onStopped(reason)
    }
}

extension ScreenRecordingSource: SCStreamOutput, SCStreamDelegate {
    @objc
    nonisolated func stream(_: SCStream, didStopWithError error: Error) {
        handleStreamStopError(error)
    }
}
