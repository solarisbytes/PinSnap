import CoreGraphics
import Foundation

extension ScrollStitcher {
    enum SearchDirection {
        case down
        case up
    }

    func isFrameUnchanged(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> Bool {
        let height = prev.height
        let step = max(1, height / 64)
        var checked = 0
        var staticRows = 0
        var totalDiff: Float = 0

        var row = 0
        while row < height {
            let diff = prev.trimmedRowDiff(rowA: row, other: curr, rowB: row)
            totalDiff += diff
            if diff <= Self.staticRowThreshold { staticRows += 1 }
            checked += 1
            row += step
        }
        return totalDiff / Float(max(checked, 1)) <= 1.2 && Float(staticRows) / Float(max(checked, 1)) >= 0.96
    }

    func findBestDownwardShift(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> ShiftMatch? {
        // Once the header/footer is locked, prefer the existing bounds so local footer changes (hover/badge) do not
        // shrink the bounds and drop frames.
        if hasConfirmedScroll, let lockedMatch = searchShift(
            prev: prev,
            curr: curr,
            stickyTop: lockedTopHeight,
            stickyBottom: lockedBottomHeight,
            direction: .down
        ) {
            return lockedMatch
        }

        let (detectedTop, detectedBottom) = detectStickyBars(prev: prev, curr: curr)
        if detectedTop >= 4 || detectedBottom >= 4, let interiorMatch = searchShift(
            prev: prev,
            curr: curr,
            stickyTop: detectedTop,
            stickyBottom: detectedBottom,
            direction: .down
        ) {
            let topIsFixed = detectedTop >= 4 && !edgeFollowsShift(
                height: detectedTop,
                isTop: true,
                shift: interiorMatch.shift,
                prev: prev,
                curr: curr
            )
            let bottomIsFixed = detectedBottom >= 4 && !edgeFollowsShift(
                height: detectedBottom,
                isTop: false,
                shift: interiorMatch.shift,
                prev: prev,
                curr: curr
            )
            return ShiftMatch(
                shift: interiorMatch.shift,
                score: interiorMatch.score,
                stickyTop: topIsFixed ? detectedTop : 0,
                stickyBottom: bottomIsFixed ? detectedBottom : 0
            )
        }
        return searchShift(prev: prev, curr: curr, stickyTop: 0, stickyBottom: 0, direction: .down)
    }

    /// Verifies whether an edge static band moves with the content by `shift`; if it does not move and matches across
    /// frames at the same position, it is a truly fixed header/footer.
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
        guard checked > 0 else { return false }
        return (diffSum / Float(checked)) <= Self.staticRowThreshold * 2
    }

    private func effectiveStickyMargins(
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature
    ) -> (top: Int, bottom: Int) {
        if hasConfirmedScroll {
            return (lockedTopHeight, lockedBottomHeight)
        }
        return detectStickyBars(prev: prev, curr: curr)
    }

    /// Detects tiny shifts in 1..<(minShiftPixels) so slow trackpad micro-scrolls are not misclassified as "scrolled
    /// too fast".
    func hasTinyShiftMatch(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> Bool {
        guard limits.minShiftPixels > 1 else { return false }
        let (stickyTop, stickyBottom) = effectiveStickyMargins(prev: prev, curr: curr)
        let scrollHeight = prev.height - stickyTop - stickyBottom
        guard scrollHeight > limits.minShiftPixels + 8 else { return false }
        for shift in 1 ..< limits.minShiftPixels {
            for direction in [SearchDirection.down, .up] {
                let matched = evaluateShift(
                    shift,
                    prev: prev,
                    curr: curr,
                    stickyTop: stickyTop,
                    scrollHeight: scrollHeight,
                    direction: direction,
                    sampleRows: 32
                )
                if matched != nil { return true }
            }
        }
        return false
    }

    func hasUpwardMatch(prev: ScrollFrameSignature, curr: ScrollFrameSignature) -> Bool {
        let (stickyTop, stickyBottom) = effectiveStickyMargins(prev: prev, curr: curr)
        let matched = searchShift(
            prev: prev,
            curr: curr,
            stickyTop: stickyTop,
            stickyBottom: stickyBottom,
            direction: .up
        )
        if matched != nil { return true }
        guard stickyTop > 0 || stickyBottom > 0 else { return false }
        return searchShift(prev: prev, curr: curr, stickyTop: 0, stickyBottom: 0, direction: .up) != nil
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

    private func searchShift(
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature,
        stickyTop: Int,
        stickyBottom: Int,
        direction: SearchDirection
    ) -> ShiftMatch? {
        let scrollHeight = prev.height - stickyTop - stickyBottom
        let minOverlap = min(
            limits.maxOverlapSearchPixels,
            max(16, Int(CGFloat(scrollHeight) * limits.minOverlapFraction))
        )
        guard scrollHeight > minOverlap + limits.minShiftPixels else { return nil }
        let maxShift = scrollHeight - minOverlap
        let informativeRows = selectInformativeRows(
            in: direction == .down ? curr : prev,
            rowRange: stickyTop ..< (prev.height - stickyBottom),
            maxCount: 40
        )
        var candidates: [(shift: Int, score: Float)] = []
        let maxCandidates = 10
        for shift in limits.minShiftPixels ... maxShift {
            guard let score = fastEvaluateShift(
                shift,
                prev: prev,
                curr: curr,
                stickyTop: stickyTop,
                scrollHeight: scrollHeight,
                direction: direction,
                informativeRows: informativeRows
            ) else { continue }
            if candidates.count < maxCandidates || score < (candidates.last?.score ?? .greatestFiniteMagnitude) {
                candidates.append((shift, score))
                candidates.sort { $0.score < $1.score }
                if candidates.count > maxCandidates { candidates.removeLast() }
            }
        }
        guard !candidates.isEmpty else { return nil }
        return verifyCandidates(
            candidates,
            prev: prev,
            curr: curr,
            stickyTop: stickyTop,
            stickyBottom: stickyBottom,
            scrollHeight: scrollHeight,
            direction: direction
        )
    }

    /// Selects feature rows with the highest, most evenly distributed texture energy in the scroll region to eliminate
    /// aliasing misses from uniform sampling on periodic text line spacing.
    private func selectInformativeRows(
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
            if bestEnergy >= Self.minMeanRowEnergy { chosen.append(bestRow) }
        }
        return chosen
    }

    // swiftlint:disable:next function_parameter_count
    private func fastEvaluateShift(
        _ shift: Int,
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature,
        stickyTop: Int,
        scrollHeight: Int,
        direction: SearchDirection,
        informativeRows: [Int]
    ) -> Float? {
        let overlap = scrollHeight - shift
        guard overlap >= 8 else { return nil }
        let sampleCount = prev.sampleCount
        let colStep = max(1, sampleCount / 16)
        let activeEnd = stickyTop + overlap
        let matchingInformativeCount = countInformativeRows(
            in: informativeRows,
            stickyTop: stickyTop,
            activeEnd: activeEnd
        )
        var totalDiff = 0
        var totalEnergy: Float = 0
        var comparisons = 0
        var testedRows = 0
        let sampleRowDiff: (Int) -> Void = { baseRow in
            let rowPrev = direction == .down ? baseRow + shift : baseRow
            let rowCurr = direction == .down ? baseRow : baseRow + shift
            totalEnergy += prev.rowEnergies[rowPrev]
            let offsetPrev = rowPrev * sampleCount
            let offsetCurr = rowCurr * sampleCount
            var col = 0
            while col < sampleCount {
                totalDiff += abs(Int(prev.rows[offsetPrev + col]) - Int(curr.rows[offsetCurr + col]))
                comparisons += 1
                col += colStep
            }
            testedRows += 1
        }
        if matchingInformativeCount >= 4 {
            for baseRow in informativeRows {
                if baseRow >= activeEnd { break }
                if baseRow >= stickyTop { sampleRowDiff(baseRow) }
            }
        } else {
            let count = min(overlap, 20)
            for idx in 0 ..< count {
                let baseRow = stickyTop + (count == 1 ? 0 : (idx * (overlap - 1)) / (count - 1))
                sampleRowDiff(baseRow)
            }
        }
        guard testedRows > 0,
              totalEnergy / Float(testedRows) >= Self.minMeanRowEnergy else { return nil }
        let meanDiff = Float(totalDiff) / Float(max(comparisons, 1))
        return meanDiff <= Self.maxMatchMAD * 2.8 ? meanDiff : nil
    }

    private func countInformativeRows(in rows: [Int], stickyTop: Int, activeEnd: Int) -> Int {
        var count = 0
        for row in rows {
            if row >= activeEnd { break }
            if row >= stickyTop { count += 1 }
        }
        return count
    }

    // swiftlint:disable:next function_parameter_count
    private func verifyCandidates(
        _ candidates: [(shift: Int, score: Float)],
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature,
        stickyTop: Int,
        stickyBottom: Int,
        scrollHeight: Int,
        direction: SearchDirection
    ) -> ShiftMatch? {
        var bestMatch: ShiftMatch?
        for entry in candidates {
            guard let score = evaluateShift(
                entry.shift,
                prev: prev,
                curr: curr,
                stickyTop: stickyTop,
                scrollHeight: scrollHeight,
                direction: direction,
                sampleRows: 48
            ) else { continue }
            let isBetter: Bool = if let existing = bestMatch {
                score < existing.score - 0.05 || (abs(score - existing.score) <= 0.05 && entry.shift < existing.shift)
            } else {
                true
            }
            if isBetter {
                bestMatch = ShiftMatch(
                    shift: entry.shift,
                    score: score,
                    stickyTop: stickyTop,
                    stickyBottom: stickyBottom
                )
            }
        }
        return bestMatch
    }

    // swiftlint:disable:next function_parameter_count
    private func evaluateShift(
        _ shift: Int,
        prev: ScrollFrameSignature,
        curr: ScrollFrameSignature,
        stickyTop: Int,
        scrollHeight: Int,
        direction: SearchDirection,
        sampleRows: Int
    ) -> Float? {
        let overlap = scrollHeight - shift
        guard overlap >= 8 else { return nil }
        let checks = min(overlap, sampleRows)
        var totalDiff: Float = 0
        var totalEnergy: Float = 0
        var goodRows = 0
        for idx in 0 ..< checks {
            let localOffset = checks == 1 ? 0 : (idx * (overlap - 1)) / (checks - 1)
            let rowPrev = direction == .down ? stickyTop + shift + localOffset : stickyTop + localOffset
            let rowCurr = direction == .down ? stickyTop + localOffset : stickyTop + shift + localOffset
            let diff = prev.trimmedRowDiff(rowA: rowPrev, other: curr, rowB: rowCurr)
            totalDiff += diff
            totalEnergy += prev.rowEnergies[rowPrev]
            if diff <= Self.maxMatchMAD * 1.4 { goodRows += 1 }
        }
        let meanDiff = totalDiff / Float(checks)
        guard totalEnergy / Float(checks) >= Self.minMeanRowEnergy, meanDiff <= Self.maxMatchMAD,
              Float(goodRows) / Float(checks) >= 0.85 else { return nil }
        return meanDiff
    }
}
