import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OSLog
import ScreenCaptureKit

/// Long-lived `SCStream` source. Delivers locked `CVPixelBuffer` bytes synchronously inside the callback scope on a
/// dedicated serial queue; never sends raw pixel buffers or full-frame copies across actor boundaries.
/// Mutable session state is protected by `stateLock`; `stop()` detaches output synchronously and stops capture async.
final class SCStreamScrollFrameSource: NSObject, ScrollFrameSource, @unchecked Sendable {
    enum FrameAction: Equatable {
        case process
        case ignore
        case stopped
        case suspended
    }

    /// SCStreamError.systemStoppedStream raw value (-3821), introduced as a named case in macOS 15.
    static let systemStoppedStreamCode = -3821

    static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "ScrollStreamSource"
    )

    private let spec: ScrollStreamSpec
    private let sampleQueue = DispatchQueue(label: "io.github.solarisbytes.PinSnap.scstream.samples")
    private let stateLock = NSLock()
    private var stream: SCStream?
    private var isStopped = false
    private var generation: UInt64 = 0
    private var excludedWindowNumbers: Set<Int>
    private var handler: (@Sendable (PixelFrameView) -> Void)?
    private var onEvent: (@Sendable (ScrollFrameSourceEvent) -> Void)?
    private var filterUpdateTask: Task<Void, Never>?
    private var filterRetryTask: Task<Void, Never>?

    init(spec: ScrollStreamSpec, excludedWindowNumbers: [Int]) {
        self.spec = spec
        self.excludedWindowNumbers = Set(excludedWindowNumbers.filter { $0 > 0 })
    }

    deinit {
        stop()
    }

    static func evaluateFrameStatus(rawStatus: Int?, hasImageBuffer: Bool) -> FrameAction {
        guard let rawStatus, let status = SCFrameStatus(rawValue: rawStatus) else {
            return hasImageBuffer ? .process : .ignore
        }
        switch status {
        case .complete:
            return hasImageBuffer ? .process : .ignore
        case .idle, .started:
            return .ignore
        case .suspended:
            return .suspended
        case .stopped:
            return .stopped
        default:
            return .ignore
        }
    }

    static func isPermissionRevokedError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain, nsError.code == SCStreamError.userDeclined.rawValue {
            return true
        }
        return false
    }

    static func isDisplayNotFoundError(_ error: Error) -> Bool {
        if let captureError = error as? ScreenCaptureError, captureError == .displayNotFound { return true }
        return false
    }

    func start(
        handler: @escaping @Sendable (PixelFrameView) -> Void,
        onEvent: @escaping @Sendable (ScrollFrameSourceEvent) -> Void
    ) async throws {
        let currentGeneration: UInt64 = stateLock.withLock {
            generation &+= 1
            isStopped = false
            self.handler = handler
            self.onEvent = onEvent
            return generation
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == spec.displayID }) else {
            throw ScreenCaptureError.displayNotFound
        }
        let initialFilter = makeFilter(for: display, content: content, excluded: currentExcludedSet())
        let stream = SCStream(
            filter: initialFilter.filter,
            configuration: makeConfiguration(),
            delegate: self
        )
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)

        let shouldContinue: Bool = stateLock.withLock {
            guard !isStopped, generation == currentGeneration else { return false }
            self.stream = stream
            return true
        }
        guard shouldContinue else {
            try? stream.removeStreamOutput(self, type: .screen)
            return
        }
        try await stream.startCapture()
        if initialFilter.missingCount > 0 {
            scheduleContentFilterRetry(initialAttempt: true)
        }
    }

    /// Synchronous detach + token invalidation, then asynchronous `stopCapture()`.
    func stop() {
        let detached: SCStream? = stateLock.withLock {
            guard !isStopped else { return nil }
            isStopped = true
            generation &+= 1
            filterUpdateTask?.cancel()
            filterUpdateTask = nil
            filterRetryTask?.cancel()
            filterRetryTask = nil
            let current = stream
            stream = nil
            handler = nil
            onEvent = nil
            return current
        }
        guard let detached else { return }
        try? detached.removeStreamOutput(self, type: .screen)
        Task {
            try? await detached.stopCapture()
        }
    }

    func updateExcludedWindowNumbers(_ windowNumbers: [Int]) {
        let cleaned = Set(windowNumbers.filter { $0 > 0 })
        stateLock.withLock {
            excludedWindowNumbers = cleaned
            filterUpdateTask?.cancel()
            filterUpdateTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                await self?.applyContentFilterUpdate()
            }
        }
    }

    private func currentExcludedSet() -> Set<Int> {
        stateLock.withLock { excludedWindowNumbers }
    }

    private func makeConfiguration() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.capturesAudio = false
        config.captureResolution = .best
        config.sourceRect = spec.sourceRect
        config.width = spec.width
        config.height = spec.height
        config.scalesToFit = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = spec.minimumFrameInterval
        config.queueDepth = spec.queueDepth
        return config
    }

    private func makeFilter(
        for display: SCDisplay,
        content: SCShareableContent,
        excluded: Set<Int>
    ) -> (filter: SCContentFilter, missingCount: Int) {
        let windows = content.windows.filter { excluded.contains(Int($0.windowID)) }
        let filter = SCContentFilter(display: display, excludingWindows: windows)
        return (filter, max(0, excluded.count - windows.count))
    }

    private func applyContentFilterUpdate() async {
        let currentStream: SCStream? = stateLock.withLock { isStopped ? nil : stream }
        guard let currentStream else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == spec.displayID }) else { return }
            let excluded = currentExcludedSet()
            let result = makeFilter(for: display, content: content, excluded: excluded)
            let stillActive: Bool = stateLock.withLock { !isStopped && self.stream === currentStream }
            guard stillActive else { return }
            try await currentStream.updateContentFilter(result.filter)
            if result.missingCount > 0 { scheduleContentFilterRetry(initialAttempt: false) }
        } catch {
            Self.logger.debug("Scroll content filter update deferred: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func scheduleContentFilterRetry(initialAttempt: Bool) {
        stateLock.withLock {
            filterRetryTask?.cancel()
            filterRetryTask = Task { [weak self] in
                let delay: Duration = initialAttempt ? .milliseconds(80) : .milliseconds(200)
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                await applyContentFilterUpdate()
            }
        }
    }

    private func emitEvent(_ event: ScrollFrameSourceEvent) {
        let callback: (@Sendable (ScrollFrameSourceEvent) -> Void)? = stateLock.withLock {
            isStopped ? nil : onEvent
        }
        callback?(event)
    }

    @objc
    nonisolated func stream(
        _: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen else { return }
        let entry: (Bool, (@Sendable (PixelFrameView) -> Void)?) = stateLock.withLock {
            (isStopped, isStopped ? nil : handler)
        }
        guard !entry.0, let handler = entry.1,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rawStatus = Self.frameStatusValue(from: sampleBuffer)
        switch Self.evaluateFrameStatus(rawStatus: rawStatus, hasImageBuffer: true) {
        case .process:
            break
        case .ignore, .suspended:
            return
        case .stopped:
            emitEvent(.interrupted(.systemStoppedStream))
            return
        }
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            emitEvent(.interrupted(.streamError("Unexpected stream pixel format")))
            return
        }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }

        let timestamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        let view = PixelFrameView(
            baseAddress: baseAddress,
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer),
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            pixelFormat: CVPixelBufferGetPixelFormatType(pixelBuffer),
            colorSpace: Self.colorSpace(from: pixelBuffer),
            timestamp: timestamp.isFinite ? timestamp : 0
        )
        let stillActive: Bool = stateLock.withLock { !isStopped }
        guard stillActive else { return }
        handler(view)
    }

    private static func frameStatusValue(from sampleBuffer: CMSampleBuffer) -> Int? {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[CFString: Any]], let first = attachments.first else { return nil }
        let value = first[SCStreamFrameInfo.status.rawValue as CFString] as? NSNumber
        return value?.intValue
    }

    private static func colorSpace(from pixelBuffer: CVPixelBuffer) -> CGColorSpace? {
        guard let raw = CVBufferCopyAttachment(pixelBuffer, kCVImageBufferCGColorSpaceKey, nil),
              CFGetTypeID(raw) == CGColorSpace.typeID else { return nil }
        return unsafeDowncast(raw, to: CGColorSpace.self)
    }
}

extension SCStreamScrollFrameSource {
    @objc
    nonisolated func stream(_: SCStream, didStopWithError error: Error) {
        let reason: ScrollInterruptionReason
        if Self.isPermissionRevokedError(error) {
            reason = .permissionRevoked
        } else {
            let nsError = error as NSError
            if nsError.domain == SCStreamErrorDomain, nsError.code == Self.systemStoppedStreamCode {
                reason = .systemStoppedStream
            } else {
                reason = .streamError(error.localizedDescription)
            }
        }
        Self.logger.info("Scroll stream stopped: \(String(describing: reason), privacy: .public)")
        emitEvent(.interrupted(reason))
    }
}

extension SCStreamScrollFrameSource: SCStreamOutput, SCStreamDelegate {}
