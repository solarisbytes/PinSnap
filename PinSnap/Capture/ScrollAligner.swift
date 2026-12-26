import CoreGraphics
import Foundation

struct ScrollStitchLimits: Equatable, Sendable {
    var maxHeightPixels: Int
    var maxTotalPixels: Int
    var minShiftPixels: Int
    var minOverlapFraction: CGFloat
    var maxOverlapSearchPixels: Int

    static let `default` = ScrollStitchLimits(
        maxHeightPixels: 32768,
        maxTotalPixels: 64_000_000,
        minShiftPixels: 4,
        minOverlapFraction: 0.12,
        maxOverlapSearchPixels: 160
    )

    static let oversizedClipboardHeight = 8000
}

enum ScrollStitchStatus: Equatable, Sendable {
    case initialized(height: Int)
    case appended(deltaHeight: Int, totalHeight: Int)
    case unchanged
    case scrolledUp
    case noOverlap
    case limitReached(totalHeight: Int)
    case widthMismatch
    case invalidFrame
    case allocationFailed
    case formatMismatch
    case colorSpaceMismatch
}

struct ScrollShiftMatch: Equatable, Sendable {
    let shift: Int
    let score: Float
    let stickyTop: Int
    let stickyBottom: Int
}

enum ScrollAlignOutcome: Equatable, Sendable {
    case highConfidence(ScrollShiftMatch)
    case ambiguous(ScrollShiftMatch)
}

/// Pure, deterministic vertical alignment over `ScrollFrameSignature` (no AppKit or screen services).
/// Static-at-zero 2D cells (fixed sidebars, stationary overlays) are pre-filtered from coarse voting and 1px
/// refinement.
/// Spatial coherence gates single-frame commits so wheel clicks and Page Down commit at once.
struct ScrollAligner: Sendable {
    static let staticRowThreshold: Float = 2.0
    static let maxMatchMAD: Float = 7.5
    static let minMeanRowEnergy: Float = 0.6
    static let blockHeight = ScrollFrameSignature.gridRowBlockHeight
    static let cellStaticThreshold: Float = 4.0

    let limits: ScrollStitchLimits
    private(set) var lockedTopHeight = 0
    private(set) var lockedBottomHeight = 0
    private(set) var hasConfirmedScroll = false
    private(set) var lastSignature: ScrollFrameSignature?

    init(limits: ScrollStitchLimits = .default) {
        self.limits = limits
    }

    mutating func reset() {
        lockedTopHeight = 0
        lockedBottomHeight = 0
        hasConfirmedScroll = false
        lastSignature = nil
    }

    mutating func registerCommit(_ match: ScrollShiftMatch, signature: ScrollFrameSignature) {
        if !hasConfirmedScroll {
            hasConfirmedScroll = true
            lockedTopHeight = match.stickyTop
            lockedBottomHeight = match.stickyBottom
        }
        lastSignature = signature
    }

    mutating func registerUncommitted(signature: ScrollFrameSignature) {
        lastSignature = signature
    }

    func effectiveStickyMargins() -> (top: Int, bottom: Int) {
        (lockedTopHeight, lockedBottomHeight)
    }

    func evaluateAgainstReference(curr: ScrollFrameSignature) -> ScrollAlignOutcome? {
        guard let prev = lastSignature else { return nil }
        return findBestDownwardShift(prev: prev, curr: curr)
    }

    func matchCandidateDownward(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> ScrollShiftMatch? {
        guard let outcome = findBestDownwardShift(prev: prev, curr: curr) else { return nil }
        if case let .highConfidence(match) = outcome { return match }
        return nil
    }

    func isFrameUnchanged(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> Bool {
        let step = max(1, prev.height / 64)
        var checked = 0
        var staticRows = 0
        var totalDiff: Float = 0
        var row = 0
        while row < prev.height {
            let diff = prev.trimmedRowDiff(rowA: row, other: curr, rowB: row)
            totalDiff += diff
            if diff <= Self.staticRowThreshold { staticRows += 1 }
            checked += 1
            row += step
        }
        return totalDiff / Float(max(checked, 1)) <= 1.2 && Float(staticRows) / Float(max(checked, 1)) >= 0.96
    }

    func hasTinyShiftMatch(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> Bool {
        guard limits.minShiftPixels > 1 else { return false }
        let margins: (top: Int, bottom: Int) = hasConfirmedScroll
            ? (lockedTopHeight, lockedBottomHeight)
            : detectStickyBars(prev: prev, curr: curr)
        let scrollHeight = prev.height - margins.top - margins.bottom
        guard scrollHeight > limits.minShiftPixels + 8 else { return false }
        let maskInfo = movedColumnMask(prev: prev, curr: curr)
        for shift in 1 ..< limits.minShiftPixels {
            for sign in [1, -1] {
                let ctx = ShiftSearchContext(
                    prev: prev,
                    curr: curr,
                    stickyTop: margins.top,
                    stickyBottom: margins.bottom,
                    movedMask: maskInfo.mask,
                    directionSign: sign
                )
                if evaluateDetailed(ctx: ctx, shift: shift, sampleRows: 32) != nil { return true }
            }
        }
        return false
    }

    func hasUpwardMatch(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> Bool {
        let margins: (top: Int, bottom: Int) = hasConfirmedScroll
            ? (lockedTopHeight, lockedBottomHeight)
            : detectStickyBars(prev: prev, curr: curr)
        let maskInfo = movedColumnMask(prev: prev, curr: curr)
        let ctx = ShiftSearchContext(
            prev: prev,
            curr: curr,
            stickyTop: margins.top,
            stickyBottom: margins.bottom,
            movedMask: maskInfo.mask,
            directionSign: -1
        )
        return coarseCandidates(in: ctx).contains { shift in
            evaluateDetailed(ctx: ctx, shift: shift, sampleRows: 48) != nil
        }
    }

    func findBestDownwardShift(
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature,
        ignoreLockedMargins: Bool = false
    ) -> ScrollAlignOutcome? {
        let maskInfo = movedColumnMask(prev: prev, curr: curr)
        if !ignoreLockedMargins, hasConfirmedScroll, let locked = bestOutcome(
            prev: prev,
            curr: curr,
            top: lockedTopHeight,
            bottom: lockedBottomHeight,
            maskInfo: maskInfo
        ) {
            return wrapOutcome(locked.match, highConfidence: locked.highConfidence)
        }
        let (detectedTop, detectedBottom) = hasConfirmedScroll
            ? (lockedTopHeight, lockedBottomHeight)
            : detectStickyBars(prev: prev, curr: curr)
        if detectedTop >= 4 || detectedBottom >= 4, let interior = bestOutcome(
            prev: prev,
            curr: curr,
            top: detectedTop,
            bottom: detectedBottom,
            maskInfo: maskInfo
        ) {
            let match = interior.match
            let topFixed = detectedTop < 4 || !edgeFollowsShift(
                height: detectedTop,
                isTop: true,
                shift: match.shift,
                prev: prev,
                curr: curr
            )
            let bottomFixed = detectedBottom < 4 || !edgeFollowsShift(
                height: detectedBottom,
                isTop: false,
                shift: match.shift,
                prev: prev,
                curr: curr
            )
            return wrapOutcome(
                ScrollShiftMatch(
                    shift: match.shift,
                    score: match.score,
                    stickyTop: topFixed ? detectedTop : 0,
                    stickyBottom: bottomFixed ? detectedBottom : 0
                ),
                highConfidence: interior.highConfidence
            )
        }
        // When locked margins are already (0, 0), `locked` above ran the identical full-viewport search; avoid
        // repeating the full coarse-to-fine pass on unmatched frames.
        if hasConfirmedScroll, lockedTopHeight == 0, lockedBottomHeight == 0 { return nil }
        let fallback = bestOutcome(prev: prev, curr: curr, top: 0, bottom: 0, maskInfo: maskInfo)
        return fallback.map { wrapOutcome($0.match, highConfidence: $0.highConfidence) }
    }

    private func wrapOutcome(_ match: ScrollShiftMatch, highConfidence: Bool) -> ScrollAlignOutcome {
        highConfidence ? .highConfidence(match) : .ambiguous(match)
    }

    func detectStickyBars(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> (top: Int, bottom: Int) {
        let height = prev.height
        let maxBar = Int(Double(height) * 0.35)
        var topBar = 0
        while topBar < maxBar, prev.trimmedRowDiff(rowA: topBar, other: curr, rowB: topBar) <= Self.staticRowThreshold {
            topBar += 1
        }
        var bottomBar = 0
        while bottomBar < maxBar, height - 1 - bottomBar >= topBar {
            let row = height - 1 - bottomBar
            guard prev.trimmedRowDiff(rowA: row, other: curr, rowB: row) <= Self.staticRowThreshold else { break }
            bottomBar += 1
        }
        return topBar + bottomBar > Int(Double(height) * 0.65) ? (0, 0) : (topBar, bottomBar)
    }

    private func edgeFollowsShift(
        height: Int,
        isTop: Bool,
        shift: Int,
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature
    ) -> Bool {
        let count = min(height, 16)
        guard count > 0 else { return true }
        let startRow = isTop ? 0 : prev.height - height
        var diffSum: Float = 0
        var checked = 0
        for idx in 0 ..< count {
            let offset = count == 1 ? 0 : (idx * (height - 1)) / (count - 1)
            let rowA = isTop ? startRow + offset + shift : startRow + offset
            let rowB = isTop ? startRow + offset : startRow + offset - shift
            guard rowA >= 0, rowA < prev.height, rowB >= 0, rowB < curr.height else { continue }
            diffSum += prev.trimmedRowDiff(rowA: rowA, other: curr, rowB: rowB)
            checked += 1
        }
        return checked > 0 && (diffSum / Float(checked)) <= Self.staticRowThreshold * 2
    }
}
