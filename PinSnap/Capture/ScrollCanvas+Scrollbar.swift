import CoreGraphics
import Foundation

extension ScrollCanvas {
    mutating func updateScrollbarBand(
        currRightEdge: ScrollScrollbarMasker.RightEdgeStrip?,
        shift: Int,
        dstTop: Int,
        appendHeight: Int,
        view: PixelFrameView
    ) {
        // Steady-state canvas pixels outside newly appended rows never change, so only scan the fresh block
        // here (O(appendHeight), not O(totalHeight)); historical pending rows are already tracked in pendingBandRows.
        if let band = lockedScrollbarBand {
            let bodyEnd = totalHeight - lockedBottomHeight
            let freshStart = max(lockedTopHeight, min(dstTop, bodyEnd))
            let freshEnd = max(freshStart, min(bodyEnd, dstTop + max(appendHeight, 0)))
            markCoveredRowsInCanvas(band: band, range: freshStart ..< freshEnd)
            backfillCleanBandRows(
                band: band,
                view: view,
                dstTop: dstTop,
                srcRowTop: viewportHeight - lockedBottomHeight - shift
            )
        }

        guard let prevEdge = prevRightEdge, let currRightEdge,
              let detected = ScrollScrollbarMasker.detectBand(
                  prev: prevEdge,
                  curr: currRightEdge,
                  shift: shift,
                  stickyTop: lockedTopHeight,
                  stickyBottom: lockedBottomHeight
              )
        else {
            if lockedScrollbarBand == nil { pendingScrollbarCandidate = nil }
            return
        }
        if let existing = lockedScrollbarBand {
            guard ScrollScrollbarMasker.canMergeBands(existing, detected) else { return }
            let merged = min(existing.lowerBound, detected.lowerBound) ..< max(existing.upperBound, detected.upperBound)
            if merged != existing {
                lockedScrollbarBand = merged
                markCoveredRowsInCanvas(band: merged, range: 0 ..< totalHeight)
            }
            return
        }
        if let pending = pendingScrollbarCandidate, ScrollScrollbarMasker.canMergeBands(pending.band, detected) {
            let merged = min(pending.band.lowerBound, detected.lowerBound) ..< max(
                pending.band.upperBound,
                detected.upperBound
            )
            let hits = pending.hits + 1
            if hits >= Self.requiredScrollbarConfirmations {
                pendingScrollbarCandidate = nil
                lockedScrollbarBand = merged
                markCoveredRowsInCanvas(band: merged, range: 0 ..< totalHeight)
            } else {
                pendingScrollbarCandidate = (band: merged, hits: hits)
            }
        } else {
            pendingScrollbarCandidate = (band: detected, hits: 1)
        }
    }

    mutating func markCoveredRowsInCanvas(band: Range<Int>, range: Range<Int>) {
        guard band.count <= ScrollScrollbarMasker.maxScrollbarWidth else { return }
        let lo = max(0, range.lowerBound)
        let hi = min(totalHeight - lockedBottomHeight, max(0, range.upperBound))
        guard lo < hi else { return }
        let canvasBase = buffer.mappingBase
        var pending = pendingBandRows
        for logicalRow in lo ..< hi {
            if pending.count >= ScrollCanvas.maxPendingBandRows { break }
            let rowOffset = (anchorRow + logicalRow) * bytesPerRow
            if !ScrollScrollbarMasker.isBandClean(base: canvasBase, rowOffset: rowOffset, band: band) {
                pending.insert(logicalRow)
            }
        }
        pendingBandRows = pending
    }

    mutating func backfillCleanBandRows(
        band: Range<Int>,
        view: PixelFrameView,
        dstTop: Int,
        srcRowTop: Int
    ) {
        guard !pendingBandRows.isEmpty, !buffer.isSealed else { return }
        let canvasBase = buffer.mappingBase
        let srcBase = view.baseAddress
        var resolved: [Int] = []
        for logicalRow in pendingBandRows {
            let viewportRow = srcRowTop + (logicalRow - dstTop)
            if viewportRow < 0 {
                // Row scrolled above the current viewport and can never re-enter during downward scrolling;
                // resolve it now with the narrow-band fallback so the pending set stays bounded by viewport size.
                if logicalRow >= 0, logicalRow < totalHeight {
                    ScrollScrollbarMasker.fillBandInPlace(
                        base: canvasBase,
                        rowOffset: (anchorRow + logicalRow) * bytesPerRow,
                        band: band
                    )
                }
                resolved.append(logicalRow)
                continue
            }
            guard viewportRow < viewportHeight else { continue }
            let srcRowOffset = viewportRow * view.bytesPerRow
            if ScrollScrollbarMasker.isBandClean(base: srcBase, rowOffset: srcRowOffset, band: band) {
                ScrollScrollbarMasker.copyBand(
                    from: srcBase,
                    srcRowOffset: srcRowOffset,
                    to: canvasBase,
                    dstRowOffset: (anchorRow + logicalRow) * bytesPerRow,
                    band: band
                )
                resolved.append(logicalRow)
            }
        }
        for row in resolved { pendingBandRows.remove(row) }
    }

    mutating func finalizePendingScrollbarRows() -> Bool {
        guard !pendingBandRows.isEmpty else { return true }
        guard let band = lockedScrollbarBand, band.count <= ScrollScrollbarMasker.maxScrollbarWidth else {
            pendingBandRows.removeAll()
            return true
        }
        guard ensureWritable() else { return false }
        let canvasBase = buffer.mappingBase
        for logicalRow in pendingBandRows where logicalRow >= 0 && logicalRow < totalHeight {
            ScrollScrollbarMasker.fillBandInPlace(
                base: canvasBase,
                rowOffset: (anchorRow + logicalRow) * bytesPerRow,
                band: band
            )
        }
        pendingBandRows.removeAll()
        return true
    }
}

extension ScrollCanvas {
    static let requiredScrollbarConfirmations = 2
    static let maxPendingBandRows = 8192

    mutating func rebaseScrollbarReference(to rightEdge: ScrollScrollbarMasker.RightEdgeStrip?) {
        prevRightEdge = rightEdge
        pendingScrollbarCandidate = nil
    }

    mutating func resetScrollbarState(prevEdge: ScrollScrollbarMasker.RightEdgeStrip?) {
        lockedScrollbarBand = nil
        pendingScrollbarCandidate = nil
        pendingBandRows.removeAll()
        prevRightEdge = prevEdge
    }
}
