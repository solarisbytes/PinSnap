import AppKit
import CoreGraphics

/// Scroll capture launch parameters (handed off from the static selection session).
struct ScrollCaptureRequest: Sendable {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let screenScale: CGFloat
    let screenPixelSize: CGSize
    let localSelectionRect: CGRect
    let globalSelectionRect: CGRect
    /// Static session crop used only as a `starting` placeholder; cleared as soon as the first stream frame commits.
    var initialCroppedImage: CGImage?
    let exportStyle: ExportStyle

    init(
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        screenScale: CGFloat,
        screenPixelSize: CGSize? = nil,
        localSelectionRect: CGRect,
        globalSelectionRect: CGRect,
        initialCroppedImage: CGImage,
        exportStyle: ExportStyle
    ) {
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.screenScale = screenScale
        self.screenPixelSize = screenPixelSize ?? CGSize(
            width: screenFrame.width * screenScale,
            height: screenFrame.height * screenScale
        )
        self.localSelectionRect = localSelectionRect
        self.globalSelectionRect = globalSelectionRect
        self.initialCroppedImage = initialCroppedImage
        self.exportStyle = exportStyle
    }
}

enum ScrollCapturePhase: Equatable, Sendable {
    case idle
    case starting
    case ready
    case capturing
    case finished
    case interrupted(ScrollInterruptionReason)
}

/// Per-source-launch cancellation token: checked inside the synchronous scoped handler so late callbacks after
/// `stop()` or rapid `Continue` never touch pipeline state.
final class ScrollSourceToken: @unchecked Sendable {
    private let lock = NSLock()
    private var valid = true

    var isValid: Bool {
        lock.withLock { valid }
    }

    func invalidate() {
        lock.withLock { valid = false }
    }
}

/// Mutable pipeline state confined strictly to the coordinator's serial `processingQueue`.
final class ScrollPipelineBox: @unchecked Sendable {
    var pipeline: ScrollCapturePipeline

    init(limits: ScrollStitchLimits, maxConsecutiveNoOverlapFrames: Int) {
        pipeline = ScrollCapturePipeline(
            limits: limits,
            maxConsecutiveNoOverlapFrames: maxConsecutiveNoOverlapFrames
        )
    }
}
