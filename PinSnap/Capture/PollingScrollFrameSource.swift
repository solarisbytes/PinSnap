import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

/// Polling `ScreenCapturing` fallback used only for non-permission stream setup failures and tests. Converts each
/// captured CGImage into scoped BGRA bytes on the fly; not used in the default `SCStream` path.
final class PollingScrollFrameSource: ScrollFrameSource, @unchecked Sendable {
    private let spec: ScrollStreamSpec
    private let localSelectionRect: CGRect
    private let screenSize: CGSize
    private let screenPixelSize: CGSize
    private let screenCaptureService: ScreenCapturing
    private let pollInterval: Duration
    private let stateLock = NSLock()
    private var task: Task<Void, Never>?
    private var excludedWindowNumbers: [Int]
    private var isStopped = false

    init(
        spec: ScrollStreamSpec,
        localSelectionRect: CGRect,
        screenSize: CGSize,
        screenPixelSize: CGSize,
        screenCaptureService: ScreenCapturing,
        pollInterval: Duration,
        excludedWindowNumbers: [Int]
    ) {
        self.spec = spec
        self.localSelectionRect = localSelectionRect
        self.screenSize = screenSize
        self.screenPixelSize = screenPixelSize
        self.screenCaptureService = screenCaptureService
        self.pollInterval = pollInterval
        self.excludedWindowNumbers = excludedWindowNumbers
    }

    deinit {
        stop()
    }

    func start(
        handler: @escaping @Sendable (PixelFrameView) -> Void,
        onEvent: @escaping @Sendable (ScrollFrameSourceEvent) -> Void
    ) async throws {
        // Defensive: a second start() on the same instance replaces the previous loop instead of leaking a
        // detached poller; production callers only ever start fresh instances.
        let previousTask: Task<Void, Never>? = stateLock.withLock {
            let existing = task
            task = nil
            isStopped = false
            return existing
        }
        previousTask?.cancel()
        let task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let state: (Bool, [Int]) = stateLock.withLock { (self.isStopped, self.excludedWindowNumbers) }
                if state.0 { return }
                do {
                    let image = try await screenCaptureService.captureRegion(
                        displayID: spec.displayID,
                        localSelectionRect: localSelectionRect,
                        screenSize: screenSize,
                        screenPixelSize: screenPixelSize,
                        excludingWindowNumbers: state.1
                    )
                    if Task.isCancelled { return }
                    let alive: Bool = stateLock.withLock { !self.isStopped }
                    if alive {
                        let timestamp = CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
                        withBGRAFrameView(from: image, timestamp: timestamp) { view in handler(view) }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    let alive: Bool = stateLock.withLock { !self.isStopped }
                    if alive { onEvent(.interrupted(.streamError(error.localizedDescription))) }
                    return
                }
                try? await Task.sleep(for: pollInterval)
            }
        }
        // If stop() ran between task creation and registration, cancel the unregistered loop instead of letting
        // it run detached from `self.task`.
        let installed = stateLock.withLock {
            guard !isStopped else { return false }
            self.task = task
            return true
        }
        if !installed {
            task.cancel()
        }
    }

    func stop() {
        let taskToCancel: Task<Void, Never>? = stateLock.withLock {
            isStopped = true
            let current = task
            task = nil
            return current
        }
        taskToCancel?.cancel()
    }

    func updateExcludedWindowNumbers(_ windowNumbers: [Int]) {
        stateLock.withLock { excludedWindowNumbers = windowNumbers.filter { $0 > 0 } }
    }
}

/// Renders a CGImage into a temporary BGRA byte buffer whose lifetime is bounded by `body`. Used by polling fallback
/// and tests to exercise the exact `PixelFrameView` contract.
func withBGRAFrameView(
    from image: CGImage,
    timestamp: TimeInterval = 0,
    body: (PixelFrameView) -> Void
) {
    let width = image.width
    let height = image.height
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let context = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: space,
        bitmapInfo: bitmapInfo
    ) else { return }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    pixels.withUnsafeBytes { raw in
        guard let baseAddress = raw.baseAddress else { return }
        body(PixelFrameView(
            baseAddress: baseAddress,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            pixelFormat: kCVPixelFormatType_32BGRA,
            colorSpace: image.colorSpace ?? space,
            timestamp: timestamp
        ))
    }
}
