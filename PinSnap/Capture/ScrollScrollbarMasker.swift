import CoreGraphics
import Foundation

/// Detects and masks the right-side scrollbar area: only when the right strip is confirmed to contain transient pixels
/// (thumb/track) that move independently of the body,
/// fill it with the adjacent clean background color from the left of that row, avoiding false cropping or smearing in
/// selections without a scrollbar.
enum ScrollScrollbarMasker {
    struct RightEdgeStrip: Sendable {
        let imageWidth: Int
        let height: Int
        let startX: Int
        let width: Int
        let rgba: [UInt8]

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
    private static let maxVisibleSampleRows = 120
    private static let visibleRowRatio: Float = 0.08

    static func captureWidth(for imageWidth: Int) -> Int {
        guard imageWidth >= minimumImageWidth else { return 0 }
        return min(
            max(Int(Double(imageWidth) * 0.08), 36),
            maxScrollbarWidth + maxRightInset + anchorColumnCount + 1
        )
    }

    static func captureRightEdge(from image: CGImage) -> RightEdgeStrip? {
        let stripWidth = captureWidth(for: image.width)
        guard stripWidth > anchorColumnCount + minScrollbarWidth, image.height >= 16 else { return nil }
        return cropRightEdgeStrip(
            from: image,
            startX: image.width - stripWidth,
            width: stripWidth
        )
    }

    /// Compares right-strip pixel consistency between the previous and current frame under `shift`, returning the
    /// scrollbar column range in global X coordinates.
    /// Uses absolute mismatch pixel count and the longest contiguous vertical mismatch run to avoid missed detection
    /// from full-height dilution on tall 2x Retina viewports with short sampling steps.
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

    /// Checks whether two candidate scrollbar bands overlap or are adjacent (gap <= 2px) to prevent incorrect merging
    /// across clean body gaps.
    static func canMergeBands(_ existing: Range<Int>, _ candidate: Range<Int>) -> Bool {
        let adjacent = candidate.lowerBound <= existing.upperBound + 2 &&
            candidate.upperBound >= existing.lowerBound - 2
        guard adjacent else { return false }
        let mergedStart = min(existing.lowerBound, candidate.lowerBound)
        let mergedEnd = max(existing.upperBound, candidate.upperBound)
        return (mergedEnd - mergedStart) <= maxScrollbarWidth
    }

    /// Crops only the target column band and its left reference pixels to quickly determine whether the image slice
    /// actually contains visible scrollbar pixels.
    static func hasVisibleBandContent(
        in image: CGImage,
        band: Range<Int>,
        rowRange: Range<Int>? = nil
    ) -> Bool {
        let clampedStart = max(1, min(band.lowerBound, image.width))
        let clampedEnd = max(clampedStart, min(band.upperBound, image.width))
        guard clampedStart < clampedEnd else { return false }
        let refStartX = max(0, clampedStart - 4)
        let cropWidth = clampedEnd - refStartX
        guard let strip = cropRightEdgeStrip(from: image, startX: refStartX, width: cropWidth) else {
            return false
        }
        let startRow = max(0, min(rowRange?.lowerBound ?? 0, strip.height))
        let endRow = max(startRow, min(rowRange?.upperBound ?? strip.height, strip.height))
        let rowCount = endRow - startRow
        guard rowCount >= 1 else { return false }

        let localStart = clampedStart - refStartX
        let localEnd = clampedEnd - refStartX
        let sampleCount = min(rowCount, maxVisibleSampleRows)
        var diffRows = 0
        for idx in 0 ..< sampleCount {
            let row = startRow + (sampleCount == 1 ? 0 : (idx * (rowCount - 1)) / (sampleCount - 1))
            let reference = referencePixel(
                in: strip.rgba,
                row: row,
                imageWidth: strip.width,
                beforeX: localStart
            )
            var rowHasDiff = false
            for localX in localStart ..< localEnd {
                let pixel = RGBAPixel(rgba: strip.rgba, offset: strip.pixelOffset(localX: localX, row: row))
                if pixel.maxChannelDiff(from: reference) > pixelMismatchThreshold {
                    rowHasDiff = true
                    break
                }
            }
            if rowHasDiff { diffRows += 1 }
        }
        let minDiffRows = max(1, min(4, sampleCount))
        return diffRows >= minDiffRows && Float(diffRows) / Float(sampleCount) >= visibleRowRatio
    }

    /// Fills the `band` column range with the median of adjacent clean background pixels to the left of each row,
    /// preserving the original color space and image width.
    static func maskBand(
        in image: CGImage,
        band: Range<Int>,
        rowRange: Range<Int>? = nil,
        colorSpace: CGColorSpace? = nil
    ) -> CGImage {
        let clampedStart = max(1, min(band.lowerBound, image.width))
        let clampedEnd = max(clampedStart, min(band.upperBound, image.width))
        let startRow = max(0, min(rowRange?.lowerBound ?? 0, image.height))
        let endRow = max(startRow, min(rowRange?.upperBound ?? image.height, image.height))
        guard clampedStart < clampedEnd, startRow < endRow else { return image }

        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
        let space = resolvedRGBColorSpace(for: image, preferred: colorSpace)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        for row in startRow ..< endRow {
            let fill = referencePixel(in: rgba, row: row, imageWidth: width, beforeX: clampedStart)
            let rowOffset = row * bytesPerRow
            for col in clampedStart ..< clampedEnd {
                let offset = rowOffset + col * 4
                rgba[offset] = fill.red
                rgba[offset + 1] = fill.green
                rgba[offset + 2] = fill.blue
                rgba[offset + 3] = fill.alpha
            }
        }
        return context.makeImage() ?? image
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
                let prevPixel = RGBAPixel(rgba: prev.rgba, offset: prev.pixelOffset(localX: localX, row: rowPrev))
                let currPixel = RGBAPixel(rgba: curr.rgba, offset: curr.pixelOffset(localX: localX, row: rowCurr))
                if prevPixel.maxChannelDiff(from: currPixel) > pixelMismatchThreshold {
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
        guard bandWidth >= minScrollbarWidth, bandWidth <= maxScrollbarWidth else { return nil }

        // Sufficient anchor columns consistent with the shift must exist on the left to prevent full-screen mismatch or
        // misclassifying right-side body content as a scrollbar.
        guard localStart >= anchorColumnCount else { return nil }
        let anchorRange = (localStart - anchorColumnCount) ..< localStart
        guard anchorRange.allSatisfy({ idx in
            metrics.mismatchRatios[idx] <= maxAnchorMismatchRatio && metrics.longestRunPixels[idx] < minRunPx
        }) else {
            return nil
        }
        return (localStart, localEnd)
    }

    private static func cropRightEdgeStrip(
        from image: CGImage,
        startX: Int,
        width: Int
    ) -> RightEdgeStrip? {
        guard width >= 1, startX >= 0, startX + width <= image.width, image.height >= 1 else {
            return nil
        }
        let cropRect = CGRect(x: startX, y: 0, width: width, height: image.height)
        guard let subImage = image.cropping(to: cropRect) else { return nil }
        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * image.height)
        let space = resolvedRGBColorSpace(for: image, preferred: nil)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &rgba,
            width: width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.draw(subImage, in: CGRect(x: 0, y: 0, width: width, height: image.height))
        return RightEdgeStrip(
            imageWidth: image.width,
            height: image.height,
            startX: startX,
            width: width,
            rgba: rgba
        )
    }

    private static func resolvedRGBColorSpace(for image: CGImage, preferred: CGColorSpace?) -> CGColorSpace {
        preferred
            ?? image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
    }
}

private struct RGBAPixel {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: UInt8

    init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(rgba: [UInt8], offset: Int) {
        red = rgba[offset]
        green = rgba[offset + 1]
        blue = rgba[offset + 2]
        alpha = rgba[offset + 3]
    }

    func maxChannelDiff(from other: RGBAPixel) -> Int {
        max(
            abs(Int(red) - Int(other.red)),
            abs(Int(green) - Int(other.green)),
            abs(Int(blue) - Int(other.blue))
        )
    }
}

/// Skips 1px next to the track's left edge (which may contain a 1px divider) and takes the per-channel median of up to
/// 3 pixels.
private func referencePixel(
    in rgba: [UInt8],
    row: Int,
    imageWidth: Int,
    beforeX: Int
) -> RGBAPixel {
    let endX = beforeX >= 4 ? beforeX - 1 : beforeX
    let startX = max(0, endX - 3)
    let rowOffset = row * imageWidth * 4
    if endX - startX >= 3 {
        let i0 = rowOffset + startX * 4
        let i1 = rowOffset + (startX + 1) * 4
        let i2 = rowOffset + (startX + 2) * 4
        return RGBAPixel(
            red: median3(rgba[i0], rgba[i1], rgba[i2]),
            green: median3(rgba[i0 + 1], rgba[i1 + 1], rgba[i2 + 1]),
            blue: median3(rgba[i0 + 2], rgba[i1 + 2], rgba[i2 + 2]),
            alpha: median3(rgba[i0 + 3], rgba[i1 + 3], rgba[i2 + 3])
        )
    }
    return RGBAPixel(rgba: rgba, offset: rowOffset + max(0, endX - 1) * 4)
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
