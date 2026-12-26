import CoreGraphics
import Foundation

struct ShiftSearchContext {
    let prev: ScrollFrameSignature
    let curr: ScrollFrameSignature
    let stickyTop: Int
    let stickyBottom: Int
    let movedMask: [Bool]
    let directionSign: Int
    let informativeRows: [Int]

    init(
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature,
        stickyTop: Int,
        stickyBottom: Int,
        movedMask: [Bool],
        directionSign: Int
    ) {
        self.prev = prev
        self.curr = curr
        self.stickyTop = stickyTop
        self.stickyBottom = stickyBottom
        self.movedMask = movedMask
        self.directionSign = directionSign
        let range = stickyTop ..< (prev.height - stickyBottom)
        informativeRows = Self.selectInformativeRows(in: curr, rowRange: range, maxCount: 48)
    }

    var scrollHeight: Int { prev.height - stickyTop - stickyBottom }

    /// Valid `baseRow` range in current-frame row coordinates so overlap rows never cross locked bars.
    func rowBounds(shift: Int) -> Range<Int> {
        let overlap = scrollHeight - shift
        guard overlap > 0 else { return 0 ..< 0 }
        if directionSign == 1 {
            return stickyTop ..< (stickyTop + overlap)
        }
        return (stickyTop + shift) ..< (stickyTop + shift + overlap)
    }

    func rowPair(baseRow: Int, shift: Int) -> (prevRow: Int, currRow: Int) {
        directionSign == 1 ? (baseRow + shift, baseRow) : (baseRow - shift, baseRow)
    }

    func isMoved(col: Int, rowCurr: Int) -> Bool {
        let cols = prev.sampleCount
        let gridRows = max(1, movedMask.count / max(cols, 1))
        let gr = min(gridRows - 1, max(0, rowCurr / ScrollAligner.blockHeight))
        guard gr >= 0, col >= 0, col < cols else { return true }
        return movedMask[gr * cols + col]
    }

    static func evenlySpacedRows(in range: Range<Int>, count: Int) -> [Int] {
        guard !range.isEmpty, count > 0 else { return [] }
        let span = min(range.count, count)
        return (0 ..< span).map { range.lowerBound + ($0 * (range.count - 1)) / max(1, span - 1) }
    }

    private static func selectInformativeRows(
        in signature: ScrollFrameSignature,
        rowRange: Range<Int>,
        maxCount: Int
    ) -> [Int] {
        guard !rowRange.isEmpty, maxCount > 0 else { return [] }
        let bucketCount = min(maxCount, rowRange.count)
        var chosen: [Int] = []
        chosen.reserveCapacity(bucketCount)
        for bucket in 0 ..< bucketCount {
            let start = rowRange.lowerBound + (bucket * rowRange.count) / bucketCount
            let end = rowRange.lowerBound + ((bucket + 1) * rowRange.count) / bucketCount
            guard start < end else { continue }
            var bestRow = start
            var bestEnergy = signature.rowEnergies[start]
            for row in (start + 1) ..< end where signature.rowEnergies[row] > bestEnergy {
                bestEnergy = signature.rowEnergies[row]
                bestRow = row
            }
            if bestEnergy >= ScrollAligner.minMeanRowEnergy { chosen.append(bestRow) }
        }
        return chosen
    }
}

struct AlignerMaskInfo {
    let mask: [Bool]
    let movedAreaFraction: Float
}

struct ShiftEvaluation {
    let score: Float
    let goodRowFraction: Float
    let spatialAgreement: Float
}

private struct RowDiffSample {
    let meanDiff: Float
    let energy: Float
    let samples: Int
    let agreed: Int
}

private struct EvaluationAccumulator {
    var totalDiff: Float = 0
    var totalEnergy: Float = 0
    var goodRows = 0
    var tested = 0
    var agreed = 0
    var samples = 0

    mutating func add(_ sample: RowDiffSample, maxMatchMAD: Float) {
        totalDiff += sample.meanDiff
        totalEnergy += sample.energy
        agreed += sample.agreed
        samples += sample.samples
        if sample.meanDiff <= maxMatchMAD * 1.4 { goodRows += 1 }
        tested += 1
    }

    func build() -> ShiftEvaluation? {
        guard tested >= 4, totalEnergy / Float(tested) >= ScrollAligner.minMeanRowEnergy else { return nil }
        let meanDiff = totalDiff / Float(tested)
        guard meanDiff <= ScrollAligner.maxMatchMAD * 2.0 else { return nil }
        return ShiftEvaluation(
            score: meanDiff,
            goodRowFraction: Float(goodRows) / Float(tested),
            spatialAgreement: samples > 0 ? Float(agreed) / Float(samples) : 0
        )
    }
}

extension ScrollAligner {
    private struct CandidateScore {
        let shift: Int
        let score: Float
    }

    struct RefineResult {
        let match: ScrollShiftMatch
        let highConfidence: Bool
    }

    func movedColumnMask(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> AlignerMaskInfo {
        let blockH = Self.blockHeight
        let gridRows = prev.height / blockH
        let cols = prev.sampleCount
        var mask = [Bool](repeating: false, count: gridRows * cols)
        var movedCount = 0
        for gr in 0 ..< gridRows {
            let rowStart = gr * blockH
            for col in 0 ..< cols {
                var diffSum = 0
                for row in rowStart ..< (rowStart + blockH) {
                    diffSum += abs(Int(prev.rows[row * cols + col]) - Int(curr.rows[row * cols + col]))
                }
                let moved = Float(diffSum) / Float(blockH) > Self.cellStaticThreshold
                mask[gr * cols + col] = moved
                if moved { movedCount += 1 }
            }
        }
        return AlignerMaskInfo(mask: mask, movedAreaFraction: Float(movedCount) / Float(max(1, mask.count)))
    }

    func coarseCandidates(in ctx: ShiftSearchContext) -> [Int] {
        let minOverlap = max(16, Int(CGFloat(ctx.scrollHeight) * limits.minOverlapFraction))
        let maxShift = ctx.scrollHeight - minOverlap
        let minShift = limits.minShiftPixels
        guard maxShift >= minShift else { return [] }
        var top: [CandidateScore] = []
        for shift in minShift ... maxShift {
            guard let score = fastCoarseScore(ctx: ctx, shift: shift) else { continue }
            if top.count < 10 || score < (top.last?.score ?? .greatestFiniteMagnitude) {
                top.append(CandidateScore(shift: shift, score: score))
                top.sort { $0.score < $1.score }
                if top.count > 10 { top.removeLast() }
            }
        }
        if top.isEmpty {
            return ShiftSearchContext.evenlySpacedRows(
                in: minShift ..< (maxShift + 1),
                count: min(maxShift - minShift + 1, 24)
            )
        }
        var centers: [Int] = []
        for entry in top {
            if centers.contains(where: { abs($0 - entry.shift) <= 2 }) { continue }
            centers.append(entry.shift)
            if centers.count >= 8 { break }
        }
        return centers
    }

    func evaluateDetailed(ctx: ShiftSearchContext, shift: Int, sampleRows: Int) -> ShiftEvaluation? {
        guard ctx.scrollHeight - shift >= 12 else { return nil }
        let bounds = ctx.rowBounds(shift: shift)
        let informativeInBounds = ctx.informativeRows.filter { bounds.contains($0) }
        var acc = EvaluationAccumulator()
        if informativeInBounds.count >= 4 {
            for baseRow in informativeInBounds {
                if let sample = rowDiffSample(ctx: ctx, baseRow: baseRow, shift: shift, colStride: sampleStride(ctx)) {
                    acc.add(sample, maxMatchMAD: Self.maxMatchMAD)
                    if acc.tested >= sampleRows { break }
                }
            }
        } else {
            let count = min(bounds.count, 20)
            for idx in 0 ..< max(0, count) {
                let baseRow = bounds.lowerBound + (count == 1 ? 0 : (idx * (bounds.count - 1)) / max(1, count - 1))
                if let sample = rowDiffSample(ctx: ctx, baseRow: baseRow, shift: shift, colStride: 2) {
                    acc.add(sample, maxMatchMAD: Self.maxMatchMAD)
                }
            }
        }
        return acc.build()
    }

    private func sampleStride(_ ctx: ShiftSearchContext) -> Int {
        max(1, ctx.prev.sampleCount / 32)
    }

    private struct BestScores {
        var high: CandidateScore?
        var ambiguous: CandidateScore?
    }

    func bestOutcome(
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature,
        top: Int,
        bottom: Int,
        maskInfo: AlignerMaskInfo
    ) -> RefineResult? {
        let ctx = ShiftSearchContext(
            prev: prev,
            curr: curr,
            stickyTop: top,
            stickyBottom: bottom,
            movedMask: maskInfo.mask,
            directionSign: 1
        )
        let minOverlap = max(16, Int(CGFloat(ctx.scrollHeight) * limits.minOverlapFraction))
        let maxShift = ctx.scrollHeight - minOverlap
        guard maxShift >= limits.minShiftPixels else { return nil }

        var shiftSet = Set<Int>()
        for center in coarseCandidates(in: ctx) {
            for shift in max(limits.minShiftPixels, center - 2) ... min(maxShift, center + 2) {
                shiftSet.insert(shift)
            }
        }
        let scores = bestScores(ctx: ctx, shifts: shiftSet.sorted(), movedAreaFraction: maskInfo.movedAreaFraction)
        let chosen = scores.high ?? scores.ambiguous
        guard let chosen else { return nil }
        return RefineResult(
            match: ScrollShiftMatch(shift: chosen.shift, score: chosen.score, stickyTop: top, stickyBottom: bottom),
            highConfidence: scores.high != nil
        )
    }

    private func bestScores(
        ctx: ShiftSearchContext,
        shifts: [Int],
        movedAreaFraction: Float
    ) -> BestScores {
        var result = BestScores()
        for shift in shifts {
            guard let eval = evaluateDetailed(ctx: ctx, shift: shift, sampleRows: 48) else { continue }
            let isHigh = eval.score <= Self.maxMatchMAD && eval.goodRowFraction >= 0.85 &&
                eval.spatialAgreement >= 0.85 && movedAreaFraction >= 0.03
            if isHigh {
                if result.high == nil || eval.score < (result.high?.score ?? .greatestFiniteMagnitude) - 0.05 {
                    result.high = CandidateScore(shift: shift, score: eval.score)
                }
            } else if isAmbiguousCandidate(eval) {
                let currentBest = result.ambiguous?.score ?? .greatestFiniteMagnitude
                if result.ambiguous == nil || eval.score < currentBest - 0.05 {
                    result.ambiguous = CandidateScore(shift: shift, score: eval.score)
                }
            }
        }
        return result
    }

    private func isAmbiguousCandidate(_ eval: ShiftEvaluation) -> Bool {
        eval.score <= Self.maxMatchMAD * 1.6 && eval.goodRowFraction >= 0.55 && eval.spatialAgreement >= 0.6
    }

    private func rowDiffSample(
        ctx: ShiftSearchContext,
        baseRow: Int,
        shift: Int,
        colStride: Int
    ) -> RowDiffSample? {
        let (rowPrev, rowCurr) = ctx.rowPair(baseRow: baseRow, shift: shift)
        guard rowPrev >= 0, rowPrev < ctx.prev.height, rowCurr >= 0, rowCurr < ctx.curr.height else { return nil }
        let cols = ctx.prev.sampleCount
        var rowDiffSum = 0
        var rowCols = 0
        var agreed = 0
        var col = 0
        while col < cols {
            if ctx.isMoved(col: col, rowCurr: rowCurr) {
                let diff = abs(Int(ctx.prev.rows[rowPrev * cols + col]) - Int(ctx.curr.rows[rowCurr * cols + col]))
                rowDiffSum += min(diff, 40)
                rowCols += 1
                if diff <= 18 { agreed += 1 }
            }
            col += colStride
        }
        guard rowCols >= 3 else { return nil }
        return RowDiffSample(
            meanDiff: Float(rowDiffSum) / Float(rowCols),
            energy: ctx.prev.rowEnergies[rowPrev],
            samples: rowCols,
            agreed: agreed
        )
    }

    private func fastCoarseScore(ctx: ShiftSearchContext, shift: Int) -> Float? {
        let bounds = ctx.rowBounds(shift: shift)
        guard bounds.count >= 8 else { return nil }
        let maxRows = 24
        let colStep = max(1, ctx.prev.sampleCount / 16)
        var totalDiff = 0
        var comparisons = 0
        var totalEnergy: Float = 0
        var tested = 0

        func accumulate(_ baseRow: Int) {
            let (rowPrev, rowCurr) = ctx.rowPair(baseRow: baseRow, shift: shift)
            guard rowPrev >= 0, rowPrev < ctx.prev.height, rowCurr >= 0, rowCurr < ctx.curr.height else { return }
            totalEnergy += ctx.prev.rowEnergies[rowPrev]
            var col = 0
            while col < ctx.prev.sampleCount {
                if ctx.isMoved(col: col, rowCurr: rowCurr) {
                    totalDiff += abs(
                        Int(ctx.prev.rows[rowPrev * ctx.prev.sampleCount + col]) -
                            Int(ctx.curr.rows[rowCurr * ctx.prev.sampleCount + col])
                    )
                    comparisons += 1
                }
                col += colStep
            }
            tested += 1
        }

        for baseRow in ctx.informativeRows where bounds.contains(baseRow) {
            accumulate(baseRow)
            if tested >= maxRows { break }
        }
        if tested < 4 {
            tested = 0
            comparisons = 0
            totalDiff = 0
            totalEnergy = 0
            let rowCount = min(bounds.count, maxRows)
            for idx in 0 ..< rowCount {
                let baseRow = bounds.lowerBound + (rowCount == 1 ? 0 : (idx * (bounds.count - 1)) / (rowCount - 1))
                accumulate(baseRow)
            }
        }
        guard tested >= 4, comparisons > 0, totalEnergy / Float(tested) >= Self.minMeanRowEnergy else { return nil }
        let meanDiff = Float(totalDiff) / Float(comparisons)
        return meanDiff <= Self.maxMatchMAD * 3 ? meanDiff : nil
    }
}
