import CoreGraphics
import CoreVideo
import Foundation

/// Serializable snapshot of capture metrics and a standalone thumbnail crossing to the main actor.
struct ScrollSessionUpdate: Sendable {
    let status: ScrollStitchStatus
    let width: Int
    let height: Int
    let frameCount: Int
    let isLimitReached: Bool
    let hasGapWarning: Bool
    let isInGapRecovery: Bool
    let consecutiveNoOverlapCount: Int
    let effectiveMaxHeight: Int
    let didCommitContent: Bool
    let thumbnail: CGImage?
}

/// Single serial capture-processing pipeline state: signature -> aligner -> contiguous canvas, plus tentative
/// 1-frame buffering for ambiguous shifts and safe automatic 2-transition gap rebase. Value type, no AppKit.
struct ScrollCapturePipeline {
    let limits: ScrollStitchLimits
    let maxConsecutiveNoOverlapFrames: Int

    private(set) var aligner: ScrollAligner
    var canvas: ScrollCanvas?
    private(set) var frameCount = 0
    private(set) var hasGapWarning = false
    private(set) var isInGapRecovery = false
    private(set) var consecutiveNoOverlapCount = 0
    private(set) var rebaseOnNextFrame = false

    private var tentativeStrip: [UInt8]?
    private var tentativeMatch: ScrollShiftMatch?
    private var tentativeSignature: ScrollFrameSignature?

    private var lastCandidateSignature: ScrollFrameSignature?
    private var previousCandidateShift: Int?

    init(limits: ScrollStitchLimits = .default, maxConsecutiveNoOverlapFrames: Int = 3) {
        self.limits = limits
        self.maxConsecutiveNoOverlapFrames = max(1, maxConsecutiveNoOverlapFrames)
        aligner = ScrollAligner(limits: limits)
    }

    var committedHeight: Int { canvas?.totalHeight ?? 0 }
    var imageWidth: Int { canvas?.width ?? 0 }

    /// Called by Continue: next complete frame safely becomes the comparison reference without dropping canvas rows.
    mutating func requestRebaseOnNextFrame() {
        rebaseOnNextFrame = true
        clearTentative()
        clearCandidateHistory()
    }

    mutating func handleSourceGap() {
        hasGapWarning = true
        isInGapRecovery = true
    }

    mutating func process(view: PixelFrameView) -> ScrollSessionUpdate {
        PerformanceSignpost.measure("ScrollCaptureProcess") {
            processScoped(view: view)
        }
    }

    private mutating func processScoped(view: PixelFrameView) -> ScrollSessionUpdate {
        if let errorStatus = validationError(for: view) {
            return makeSnapshot(status: errorStatus, thumbnail: nil, didCommit: false)
        }
        guard let signature = ScrollFrameSignature(view: view) else {
            return makeSnapshot(status: .invalidFrame, thumbnail: nil, didCommit: false)
        }
        let rightEdge = ScrollScrollbarMasker.captureRightEdge(from: view)
        if canvas == nil {
            return initializeCanvas(view: view, signature: signature, rightEdge: rightEdge)
        }
        if rebaseOnNextFrame {
            rebaseOnNextFrame = false
            aligner.registerUncommitted(signature: signature)
            canvas?.rebaseScrollbarReference(to: rightEdge)
            consecutiveNoOverlapCount = 0
            isInGapRecovery = false
            return makeSnapshot(status: .unchanged, thumbnail: nil, didCommit: false)
        }
        guard let referenceSignature = aligner.lastSignature else {
            return makeSnapshot(status: .invalidFrame, thumbnail: nil, didCommit: false)
        }
        if aligner.isFrameUnchanged(prev: referenceSignature, curr: signature) {
            resetAlignmentTracking()
            return makeSnapshot(status: .unchanged, thumbnail: nil, didCommit: false)
        }
        if let outcome = aligner.evaluateAgainstReference(curr: signature) {
            switch outcome {
            case let .highConfidence(match):
                clearTentative()
                resetAlignmentTracking()
                return commit(match: match, view: view, signature: signature, rightEdge: rightEdge)
            case let .ambiguous(match):
                return handleAmbiguous(match: match, view: view, signature: signature, rightEdge: rightEdge)
            }
        }
        return handleUnmatchedDirection(
            referenceSignature: referenceSignature,
            signature: signature,
            view: view,
            rightEdge: rightEdge
        )
    }

    private mutating func handleUnmatchedDirection(
        referenceSignature: ScrollFrameSignature,
        signature: ScrollFrameSignature,
        view: PixelFrameView,
        rightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    ) -> ScrollSessionUpdate {
        if aligner.hasTinyShiftMatch(prev: referenceSignature, curr: signature) {
            // Keep committed high-water reference so 1-3px micro-scrolls accumulate past minShiftPixels.
            resetAlignmentTracking()
            return makeSnapshot(status: .unchanged, thumbnail: nil, didCommit: false)
        }
        if aligner.hasUpwardMatch(prev: referenceSignature, curr: signature) {
            clearTentative()
            consecutiveNoOverlapCount = 0
            return makeSnapshot(status: .scrolledUp, thumbnail: nil, didCommit: false)
        }
        return handleNoOverlap(view: view, signature: signature, rightEdge: rightEdge)
    }

    private func validationError(for view: PixelFrameView) -> ScrollStitchStatus? {
        guard view.pixelFormat == kCVPixelFormatType_32BGRA else { return .formatMismatch }
        guard let canvas else { return nil }
        if view.width != canvas.width { return .widthMismatch }
        if view.height != canvas.viewportHeight { return .invalidFrame }
        if resolvedColorSpace(view.colorSpace) != canvas.colorSpace { return .colorSpaceMismatch }
        return nil
    }

    private mutating func initializeCanvas(
        view: PixelFrameView,
        signature: ScrollFrameSignature,
        rightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    ) -> ScrollSessionUpdate {
        guard let newCanvas = ScrollCanvas(
            width: view.width,
            viewportHeight: view.height,
            colorSpace: resolvedColorSpace(view.colorSpace),
            limits: limits
        ) else {
            return makeSnapshot(status: .allocationFailed, thumbnail: nil, didCommit: false)
        }
        canvas = newCanvas
        guard canvas?.initializeFirstFrame(view: view, rightEdge: rightEdge) == true else {
            canvas = nil
            return makeSnapshot(status: .invalidFrame, thumbnail: nil, didCommit: false)
        }
        aligner.registerUncommitted(signature: signature)
        frameCount = 1
        let initialHeight = canvas?.totalHeight ?? view.height
        if canvas?.isLimitReached == true {
            return finishStatus(.limitReached(totalHeight: initialHeight))
        }
        return finishStatus(.initialized(height: initialHeight))
    }

    private mutating func resetAlignmentTracking() {
        // Tentative strips are anchored to the committed reference; once the view returns to that reference or a
        // tiny shift keeps the committed baseline, flushing the old tentative strip would append stale rows.
        clearTentative()
        consecutiveNoOverlapCount = 0
        isInGapRecovery = false
        clearCandidateHistory()
    }

    /// Flushes any 1-frame tentative strip into the canvas (used on Done and before export).
    @discardableResult
    mutating func resolveTentativeOnDone() -> ScrollStitchStatus? {
        guard let strip = tentativeStrip, let match = tentativeMatch, let signature = tentativeSignature,
              canvas != nil
        else {
            return nil
        }
        clearTentative()
        aligner.registerCommit(match, signature: signature)
        let status = canvas?.appendCopiedBlock(strip, shift: match.shift, footerHeight: aligner.lockedBottomHeight)
        if status != nil { frameCount += 1 }
        return status
    }

    mutating func renderExportImage() -> CGImage? {
        _ = resolveTentativeOnDone()
        return canvas?.makeUnstyledImage()
    }

    mutating func renderThumbnail() -> CGImage? {
        canvas?.renderPreviewThumbnail()
    }

    // MARK: - Private

    private mutating func commit(
        match: ScrollShiftMatch,
        view: PixelFrameView,
        signature: ScrollFrameSignature,
        rightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    ) -> ScrollSessionUpdate {
        aligner.registerCommit(match, signature: signature)
        canvas?.lockStickyIfNeeded(top: aligner.lockedTopHeight, bottom: aligner.lockedBottomHeight)
        let status = canvas?.appendDownward(view: view, shift: match.shift, rightEdge: rightEdge) ?? .invalidFrame
        switch status {
        case .appended, .limitReached:
            frameCount += 1
            if case .limitReached = status {
                return finishStatus(status)
            }
            let thumb = PerformanceSignpost.measure("ScrollPreviewGenerate") { canvas?.renderPreviewThumbnail() }
            return makeSnapshot(status: status, thumbnail: thumb, didCommit: true)
        default:
            return makeSnapshot(status: status, thumbnail: nil, didCommit: false)
        }
    }

    private mutating func handleAmbiguous(
        match: ScrollShiftMatch,
        view: PixelFrameView,
        signature: ScrollFrameSignature,
        rightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    ) -> ScrollSessionUpdate {
        // Two consecutive frames agreeing on downward motion from a tentative baseline resolve immediately.
        let confirmedByNextFrame = tentativeSignature.flatMap {
            aligner.matchCandidateDownward(prev: $0, curr: signature)
        } != nil
        if confirmedByNextFrame {
            clearTentative()
            clearCandidateHistory()
            consecutiveNoOverlapCount = 0
            isInGapRecovery = false
            return commit(match: match, view: view, signature: signature, rightEdge: rightEdge)
        }

        let bottom = aligner.hasConfirmedScroll ? aligner.lockedBottomHeight : match.stickyBottom
        let srcTop = view.height - bottom - match.shift
        let blockRows = match.shift + bottom
        guard srcTop >= 0, blockRows > 0, srcTop + blockRows <= view.height else {
            return makeSnapshot(status: .unchanged, thumbnail: nil, didCommit: false)
        }
        let byteCount = blockRows * view.bytesPerRow
        var bytes = [UInt8](repeating: 0, count: byteCount)
        bytes.withUnsafeMutableBytes { raw in
            guard let dst = raw.baseAddress else { return }
            for idx in 0 ..< blockRows {
                let src = view.baseAddress.advanced(by: (srcTop + idx) * view.bytesPerRow)
                dst.advanced(by: idx * view.bytesPerRow).copyMemory(from: src, byteCount: view.bytesPerRow)
            }
        }
        tentativeStrip = bytes
        tentativeSignature = signature
        tentativeMatch = ScrollShiftMatch(
            shift: match.shift,
            score: match.score,
            stickyTop: aligner.hasConfirmedScroll ? aligner.lockedTopHeight : match.stickyTop,
            stickyBottom: bottom
        )
        consecutiveNoOverlapCount = 0
        return makeSnapshot(status: .unchanged, thumbnail: nil, didCommit: false)
    }

    private mutating func handleNoOverlap(
        view: PixelFrameView,
        signature: ScrollFrameSignature,
        rightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    ) -> ScrollSessionUpdate {
        // No-overlap breaks the 1-frame tentative window; never carry an unconfirmed strip across missed frames.
        clearTentative()
        consecutiveNoOverlapCount += 1
        isInGapRecovery = consecutiveNoOverlapCount >= maxConsecutiveNoOverlapFrames

        let transitionMatch = lastCandidateSignature.flatMap {
            aligner.matchCandidateDownward(prev: $0, curr: signature)
        }
        let minCandidateCount = max(2, maxConsecutiveNoOverlapFrames)
        var isConfirmedReentry = false
        if consecutiveNoOverlapCount >= minCandidateCount {
            if let previousCandidateShift, let transitionMatch {
                isConfirmedReentry = mutuallyConsistentShifts(previousCandidateShift, transitionMatch.shift)
            }
        }
        if isConfirmedReentry, let transition = transitionMatch {
            // Confirmed re-entry: append newly confirmed post-gap viewport rows and advance reference to current.
            clearTentative()
            let bottom = aligner.lockedBottomHeight
            canvas?.lockStickyIfNeeded(top: aligner.lockedTopHeight, bottom: bottom)
            let status = canvas?
                .appendDownward(view: view, shift: transition.shift, rightEdge: rightEdge) ?? .invalidFrame
            switch status {
            case .appended, .limitReached:
                break
            default:
                return makeSnapshot(status: status, thumbnail: nil, didCommit: false)
            }
            aligner.registerUncommitted(signature: signature)
            clearCandidateHistory()
            consecutiveNoOverlapCount = 0
            isInGapRecovery = false
            hasGapWarning = true
            if case .limitReached = status { return finishStatus(status) }
            frameCount += 1
            let thumb = canvas?.renderPreviewThumbnail()
            return makeSnapshot(status: status, thumbnail: thumb, didCommit: true)
        }

        previousCandidateShift = transitionMatch?.shift
        lastCandidateSignature = signature
        return makeSnapshot(status: .noOverlap, thumbnail: nil, didCommit: false)
    }

    private func mutuallyConsistentShifts(_ first: Int, _ second: Int) -> Bool {
        guard first >= limits.minShiftPixels, second >= limits.minShiftPixels else { return false }
        let larger = max(first, second)
        let smaller = min(first, second)
        return Float(smaller) >= Float(larger) * 0.4
    }

    private mutating func finishStatus(_ status: ScrollStitchStatus) -> ScrollSessionUpdate {
        let thumb = canvas?.renderPreviewThumbnail()
        return makeSnapshot(status: status, thumbnail: thumb, didCommit: true)
    }

    private mutating func clearTentative() {
        tentativeStrip = nil
        tentativeMatch = nil
        tentativeSignature = nil
    }

    private mutating func clearCandidateHistory() {
        lastCandidateSignature = nil
        previousCandidateShift = nil
    }

    private func resolvedColorSpace(_ incoming: CGColorSpace?) -> CGColorSpace {
        incoming.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
    }
}

private extension ScrollCapturePipeline {
    func makeSnapshot(
        status: ScrollStitchStatus,
        thumbnail: CGImage?,
        didCommit: Bool
    ) -> ScrollSessionUpdate {
        ScrollSessionUpdate(
            status: status,
            width: canvas?.width ?? 0,
            height: canvas?.totalHeight ?? 0,
            frameCount: frameCount,
            isLimitReached: canvas?.isLimitReached ?? false,
            hasGapWarning: hasGapWarning,
            isInGapRecovery: isInGapRecovery,
            consecutiveNoOverlapCount: consecutiveNoOverlapCount,
            effectiveMaxHeight: canvas?.effectiveMaxHeight ?? limits.maxHeightPixels,
            didCommitContent: didCommit,
            thumbnail: thumbnail
        )
    }
}
