import CoreGraphics
import Foundation

extension ScrollStitcher {
    mutating func updateScrollbarBand(
        currRightEdge: ScrollScrollbarMasker.RightEdgeStrip?,
        match: ShiftMatch
    ) {
        guard let prevEdge = prevRightEdge, let currEdge = currRightEdge,
              let detected = ScrollScrollbarMasker.detectBand(
                  prev: prevEdge,
                  curr: currEdge,
                  shift: match.shift,
                  stickyTop: lockedTopHeight,
                  stickyBottom: lockedBottomHeight
              )
        else {
            if lockedScrollbarBand == nil {
                pendingScrollbarCandidate = nil
            }
            return
        }
        if let existing = lockedScrollbarBand {
            guard ScrollScrollbarMasker.canMergeBands(existing, detected) else { return }
            let merged = min(existing.lowerBound, detected.lowerBound) ..< max(existing.upperBound, detected.upperBound)
            if merged != existing {
                lockedScrollbarBand = merged
                retroactivelyMaskExistingSlices(band: merged)
            }
            return
        }
        if let pending = pendingScrollbarCandidate, ScrollScrollbarMasker.canMergeBands(pending.band, detected) {
            let merged = min(pending.band.lowerBound, detected.lowerBound) ..<
                max(pending.band.upperBound, detected.upperBound)
            let hits = pending.hits + 1
            if hits >= Self.requiredScrollbarConfirmations {
                pendingScrollbarCandidate = nil
                lockedScrollbarBand = merged
                retroactivelyMaskExistingSlices(band: merged)
            } else {
                pendingScrollbarCandidate = (band: merged, hits: hits)
            }
        } else {
            pendingScrollbarCandidate = (band: detected, hits: 1)
        }
    }

    /// On first confirmation or adjacent band expansion, retroactively mask only early slices (including the first
    /// frame) that actually contain visible scrollbar pixels.
    private mutating func retroactivelyMaskExistingSlices(band: Range<Int>) {
        if let base = baseSlice {
            let rowRange = lockedTopHeight ..< base.height
            if ScrollScrollbarMasker.hasVisibleBandContent(in: base, band: band, rowRange: rowRange) {
                baseSlice = ScrollScrollbarMasker.maskBand(
                    in: base,
                    band: band,
                    rowRange: rowRange,
                    colorSpace: colorSpace
                )
            }
        }
        for idx in bodySlices.indices where ScrollScrollbarMasker.hasVisibleBandContent(
            in: bodySlices[idx],
            band: band
        ) {
            bodySlices[idx] = ScrollScrollbarMasker.maskBand(
                in: bodySlices[idx],
                band: band,
                colorSpace: colorSpace
            )
        }
    }
}
