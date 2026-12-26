import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

/// Scoped, non-owning view over a locked pixel buffer. Valid only for the duration of the synchronous frame callback.
/// Never retain this value or let its `baseAddress` escape past the unlock point.
struct PixelFrameView {
    let baseAddress: UnsafeRawPointer
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let pixelFormat: OSType
    let colorSpace: CGColorSpace?
    let timestamp: TimeInterval

    static let bgraPixelFormat = kCVPixelFormatType_32BGRA
}

enum ScrollInterruptionReason: Equatable, Sendable {
    case permissionRevoked
    case systemStoppedStream
    case displayUnavailable
    case displayChanged
    case streamError(String)
}

enum ScrollFrameSourceEvent: Sendable {
    /// Observable source-layer backpressure skip (never inferred from timestamp deltas).
    case gap
    case interrupted(ScrollInterruptionReason)
}

/// Pixel-aligned stream parameters derived from the session selection.
struct ScrollStreamSpec: Sendable, Equatable {
    let displayID: CGDirectDisplayID
    let sourceRect: CGRect
    let width: Int
    let height: Int
    let minimumFrameInterval: CMTime
    let queueDepth: Int

    init(
        displayID: CGDirectDisplayID,
        sourceRect: CGRect,
        width: Int,
        height: Int,
        frameIntervalSeconds: Double = 1.0 / 30.0,
        queueDepth: Int = 4
    ) {
        self.displayID = displayID
        self.sourceRect = sourceRect
        self.width = max(1, width)
        self.height = max(1, height)
        minimumFrameInterval = CMTime(seconds: frameIntervalSeconds, preferredTimescale: 600)
        self.queueDepth = queueDepth
    }
}

/// Continuous source of scoped pixel frames. `stop()` must synchronously detach delivery and invalidate callbacks.
protocol ScrollFrameSource: AnyObject, Sendable {
    func start(
        handler: @escaping @Sendable (PixelFrameView) -> Void,
        onEvent: @escaping @Sendable (ScrollFrameSourceEvent) -> Void
    ) async throws

    func stop()

    func updateExcludedWindowNumbers(_ windowNumbers: [Int])
}

extension ScrollFrameSource {
    func updateExcludedWindowNumbers(_: [Int]) {}
}
