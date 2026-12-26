import CoreGraphics
import Foundation

/// Detects narrow scrollbar bands on the right edge using 2-frame confirmation. All operations work on raw narrow-band
/// pixels so `ScrollCanvas` can patch in place without full-slice or full-canvas redraws. Channel diffs and medians are
/// symmetric, so the same math applies to BGRA memory byte order.
enum ScrollScrollbarMasker {
    struct RightEdgeStrip: Sendable {
        let imageWidth: Int
        let height: Int
        let startX: Int
        let width: Int
        let pixels: [UInt8]

        func pixelOffset(localX: Int, row: Int) -> Int {
            (row * width + localX) * 4
        }
    }

    static let minimumImageWidth = 160
    static let maxScrollbarWidth = 40
    private static let maxRightInset = 14
    private static let minScrollbarWidth = 4
    private static let anchorColumnCount = 3
    private static let pixelMismatchThreshold = 8
    private static let maxAnchorMismatchRatio: Float = 0.05
    private static let maxVerticalSamples = 400

    static func captureWidth(for imageWidth: Int) -> Int {
        guard imageWidth >= minimumImageWidth else { return 0 }
        return min(
            max(Int(Double(imageWidth) * 0.08), 36),
            maxScrollbarWidth + maxRightInset + anchorColumnCount + 1
        )
    }

    static func captureRightEdge(from view: PixelFrameView) -> RightEdgeStrip? {
        captureRightEdge(
            baseAddress: view.baseAddress,
            bytesPerRow: view.bytesPerRow,
            imageWidth: view.width,
            imageHeight: view.height
        )
    }

    static func captureRightEdge(
        baseAddress: UnsafeRawPointer,
        bytesPerRow: Int,
        imageWidth: Int,
        imageHeight: Int
    ) -> RightEdgeStrip? {
        let stripWidth = captureWidth(for: imageWidth)
        guard stripWidth > anchorColumnCount + minScrollbarWidth, imageHeight >= 16 else { return nil }
        let startX = imageWidth - stripWidth
        var pixels = [UInt8](repeating: 0, count: stripWidth * imageHeight * 4)
        pixels.withUnsafeMutableBytes { rawBuffer in
            guard let dstBase = rawBuffer.baseAddress else { return }
            for row in 0 ..< imageHeight {
                let src = baseAddress.advanced(by: row * bytesPerRow + startX * 4)
                let dst = dstBase.advanced(by: row * stripWidth * 4)
                dst.copyMemory(from: src, byteCount: stripWidth * 4)
            }
        }
        return RightEdgeStrip(
            imageWidth: imageWidth,
            height: imageHeight,
            startX: startX,
            width: stripWidth,
            pixels: pixels
        )
    }

    static func detectBand(
        prev: RightEdgeStrip,
        curr: RightEdgeStrip,
        shift: Int,
        stickyTop: Int,
        stickyBottom: Int
    ) -> Range<Int>? {
        guard prev.imageWidth == curr.imageWidth,
              prev.height == curr.height,
              prev.width == curr.width,
              shift > 0
        else { return nil }
        let scrollHeight = curr.height - stickyTop - stickyBottom
        let overlap = scrollHeight - shift
        guard overlap >= 16 else { return nil }

        let metrics = computeColumnMetrics(
            prev: prev,
            curr: curr,
            shift: shift,
            stickyTop: stickyTop,
            overlap: overlap
        )
        guard let (localStart, localEnd) = locateCandidateBand(
            metrics: metrics,
            stripWidth: curr.width,
            overlap: overlap
        ) else {
            return nil
        }
        return (curr.startX + localStart) ..< (curr.startX + localEnd)
    }

    static func canMergeBands(_ existing: Range<Int>, _ candidate: Range<Int>) -> Bool {
        let adjacent = candidate.lowerBound <= existing.upperBound + 2 &&
            candidate.upperBound >= existing.lowerBound - 2
        guard adjacent else { return false }
        let mergedStart = min(existing.lowerBound, candidate.lowerBound)
        let mergedEnd = max(existing.upperBound, candidate.upperBound)
        return (mergedEnd - mergedStart) <= maxScrollbarWidth
    }

    /// Per-row neighbor median from clean pixels just left of `bandStart`, written directly into the band columns.
    static func fillBandInPlace(
        base: UnsafeMutableRawPointer,
        rowOffset: Int,
        band: Range<Int>
    ) {
        let refPixel = neighborReference(base: base, rowOffset: rowOffset, beforeX: band.lowerBound)
        for col in band {
            let dst = base.advanced(by: rowOffset + col * 4)
            dst.storeBytes(of: refPixel.b0, toByteOffset: 0, as: UInt8.self)
            dst.storeBytes(of: refPixel.b1, toByteOffset: 1, as: UInt8.self)
            dst.storeBytes(of: refPixel.b2, toByteOffset: 2, as: UInt8.self)
            dst.storeBytes(of: refPixel.b3, toByteOffset: 3, as: UInt8.self)
        }
    }

    static func isBandClean(base: UnsafeRawPointer, rowOffset: Int, band: Range<Int>) -> Bool {
        let ref = neighborReference(base: base, rowOffset: rowOffset, beforeX: band.lowerBound)
        for col in band {
            let pixelPtr = base.advanced(by: rowOffset + col * 4)
            let b0 = Int(pixelPtr.load(fromByteOffset: 0, as: UInt8.self))
            let b1 = Int(pixelPtr.load(fromByteOffset: 1, as: UInt8.self))
            let b2 = Int(pixelPtr.load(fromByteOffset: 2, as: UInt8.self))
            if max(abs(b0 - Int(ref.b0)), abs(b1 - Int(ref.b1)), abs(b2 - Int(ref.b2))) > pixelMismatchThreshold {
                return false
            }
        }
        return true
    }

    static func copyBand(
        from srcBase: UnsafeRawPointer,
        srcRowOffset: Int,
        to dstBase: UnsafeMutableRawPointer,
        dstRowOffset: Int,
        band: Range<Int>
    ) {
        let count = band.count * 4
        guard count > 0 else { return }
        dstBase.advanced(by: dstRowOffset + band.lowerBound * 4)
            .copyMemory(from: srcBase.advanced(by: srcRowOffset + band.lowerBound * 4), byteCount: count)
    }

    private static func neighborReference(
        base: UnsafeRawPointer,
        rowOffset: Int,
        beforeX: Int
    ) -> BandColor {
        let endX = beforeX >= 4 ? beforeX - 1 : beforeX
        let startX = max(0, endX - 3)
        if endX - startX >= 3 {
            func sample(_ colIdx: Int) -> BandColor {
                let pixelPtr = base.advanced(by: rowOffset + colIdx * 4)
                return BandColor(
                    b0: pixelPtr.load(fromByteOffset: 0, as: UInt8.self),
                    b1: pixelPtr.load(fromByteOffset: 1, as: UInt8.self),
                    b2: pixelPtr.load(fromByteOffset: 2, as: UInt8.self),
                    b3: pixelPtr.load(fromByteOffset: 3, as: UInt8.self)
                )
            }
            let first = sample(startX)
            let second = sample(startX + 1)
            let third = sample(startX + 2)
            return BandColor(
                b0: median3(first.b0, second.b0, third.b0),
                b1: median3(first.b1, second.b1, third.b1),
                b2: median3(first.b2, second.b2, third.b2),
                b3: median3(first.b3, second.b3, third.b3)
            )
        }
        let pixelPtr = base.advanced(by: rowOffset + max(0, endX - 1) * 4)
        return BandColor(
            b0: pixelPtr.load(fromByteOffset: 0, as: UInt8.self),
            b1: pixelPtr.load(fromByteOffset: 1, as: UInt8.self),
            b2: pixelPtr.load(fromByteOffset: 2, as: UInt8.self),
            b3: pixelPtr.load(fromByteOffset: 3, as: UInt8.self)
        )
    }

    struct BandColor {
        let b0: UInt8
        let b1: UInt8
        let b2: UInt8
        let b3: UInt8
    }

    private struct ColumnMetrics {
        let mismatchPixels: [Int]
        let longestRunPixels: [Int]
        let mismatchRatios: [Float]
    }

    private static func computeColumnMetrics(
        prev: RightEdgeStrip,
        curr: RightEdgeStrip,
        shift: Int,
        stickyTop: Int,
        overlap: Int
    ) -> ColumnMetrics {
        let step = max(1, overlap / maxVerticalSamples)
        var counts = [Int](repeating: 0, count: curr.width)
        var currentRun = [Int](repeating: 0, count: curr.width)
        var longestRun = [Int](repeating: 0, count: curr.width)
        var samples = 0
        var localOffset = 0
        while localOffset < overlap {
            let rowPrev = stickyTop + shift + localOffset
            let rowCurr = stickyTop + localOffset
            for localX in 0 ..< curr.width {
                let prevOffset = prev.pixelOffset(localX: localX, row: rowPrev)
                let currOffset = curr.pixelOffset(localX: localX, row: rowCurr)
                var diff = 0
                for channel in 0 ..< 3 {
                    let prevVal = Int(prev.pixels[prevOffset + channel])
                    let currVal = Int(curr.pixels[currOffset + channel])
                    diff = max(diff, abs(prevVal - currVal))
                }
                if diff > pixelMismatchThreshold {
                    counts[localX] += 1
                    currentRun[localX] += 1
                    if currentRun[localX] > longestRun[localX] {
                        longestRun[localX] = currentRun[localX]
                    }
                } else {
                    currentRun[localX] = 0
                }
            }
            samples += 1
            localOffset += step
        }
        let denom = Float(max(samples, 1))
        return ColumnMetrics(
            mismatchPixels: counts.map { $0 * step },
            longestRunPixels: longestRun.map { $0 * step },
            mismatchRatios: counts.map { Float($0) / denom }
        )
    }

    private static func locateCandidateBand(
        metrics: ColumnMetrics,
        stripWidth: Int,
        overlap: Int
    ) -> (Int, Int)? {
        let minMismatchPx = max(12, min(28, overlap / 4))
        let minRunPx = max(8, min(14, overlap / 6))
        let minEdgeMismatchPx = max(6, min(14, overlap / 8))

        guard let rightmostActive = (0 ..< stripWidth).last(where: { idx in
            metrics.mismatchPixels[idx] >= minMismatchPx && metrics.longestRunPixels[idx] >= minRunPx
        }) else {
            return nil
        }
        let rightGap = stripWidth - 1 - rightmostActive
        guard rightGap <= maxRightInset else { return nil }

        var localStart = rightmostActive
        while localStart > 0, metrics.mismatchPixels[localStart - 1] >= minEdgeMismatchPx {
            localStart -= 1
        }
        var localEnd = rightmostActive + 1
        while localEnd < stripWidth, metrics.mismatchPixels[localEnd] >= minEdgeMismatchPx {
            localEnd += 1
        }
        let bandWidth = localEnd - localStart
        guard bandWidth >= minScrollbarWidth, bandWidth <= maxScrollbarWidth,
              localStart >= anchorColumnCount else { return nil }
        let anchorRange = (localStart - anchorColumnCount) ..< localStart
        guard anchorRange.allSatisfy({ idx in
            metrics.mismatchRatios[idx] <= maxAnchorMismatchRatio && metrics.longestRunPixels[idx] < minRunPx
        }) else {
            return nil
        }
        return (localStart, localEnd)
    }
}

private func median3(_ first: UInt8, _ second: UInt8, _ third: UInt8) -> UInt8 {
    if first > second {
        if second > third { return second }
        return first > third ? third : first
    } else {
        if first > third { return first }
        return second > third ? third : second
    }
}
