import CoreGraphics
import Foundation

/// Safety limits for scroll capture to prevent Retina ultra-tall images from spiking memory or stalling export.
struct ScrollStitchLimits: Equatable, Sendable {
    var maxHeightPixels: Int
    var maxTotalPixels: Int
    var minShiftPixels: Int
    var minOverlapFraction: CGFloat
    var maxOverlapSearchPixels: Int

    static let `default` = ScrollStitchLimits(
        maxHeightPixels: 16384,
        // About 128 MB of uncompressed RGBA pixel budget, leaving headroom for final composition, style overlays, and
        // export peaks.
        maxTotalPixels: 32_000_000,
        minShiftPixels: 4,
        minOverlapFraction: 0.12,
        maxOverlapSearchPixels: 160
    )

    static let oversizedClipboardHeight = 8000
}

/// Result of stitching a single frame.
enum ScrollStitchStatus: Equatable, Sendable {
    case initialized(height: Int)
    case appended(deltaHeight: Int, totalHeight: Int)
    case unchanged
    case scrolledUp
    case noOverlap
    case limitReached(totalHeight: Int)
    case widthMismatch
    case invalidFrame
}

/// Grayscale row signature of a single frame for fast vertical shift detection, static-frame deduplication, and fixed
/// header/footer detection.
/// Draws the source image into a downsampled buffer directly, avoiding a full RGBA pixel array allocation per frame.
struct ScrollFrameSignature: Sendable {
    let width: Int
    let height: Int
    let sampleCount: Int
    let rows: [UInt8] // height * sampleCount
    let rowEnergies: [Float] // Average gradient of adjacent samples per row, used to filter false matches on solid
    // blank rows

    static func build(from image: CGImage, maxSamples: Int = 96) -> ScrollFrameSignature? {
        let width = image.width
        let height = image.height
        guard width >= 2, height >= 8 else { return nil }

        // When wide enough, skip the rightmost scrollbar area (about 4.5%, capped at 36px to cover a 2x Retina
        // scrollbar) so the thumb does not disturb content alignment.
        let scrollbarMargin = width >= ScrollScrollbarMasker.minimumImageWidth
            ? min(max(Int(Double(width) * 0.045), 14), 36)
            : 0
        let activeWidth = max(width - scrollbarMargin, 2)
        let sampleCount = min(activeWidth, max(8, maxSamples))
        let cropRect = CGRect(x: 0, y: 0, width: activeWidth, height: height)
        let sourceImage = scrollbarMargin > 0 ? (image.cropping(to: cropRect) ?? image) : image

        guard let rgba = renderDownsampledRGBA(from: sourceImage, sampleCount: sampleCount, height: height) else {
            return nil
        }

        let bytesPerRow = sampleCount * 4
        var rows = [UInt8](repeating: 0, count: height * sampleCount)
        var energies = [Float](repeating: 0, count: height)
        for row in 0 ..< height {
            let srcRowOffset = row * bytesPerRow
            let dstRowOffset = row * sampleCount
            var energySum = 0
            var previousLuma = 0
            for idx in 0 ..< sampleCount {
                let px = srcRowOffset + idx * 4
                let luma = (Int(rgba[px]) * 77 + Int(rgba[px + 1]) * 150 + Int(rgba[px + 2]) * 29) >> 8
                rows[dstRowOffset + idx] = UInt8(luma)
                if idx > 0 { energySum += abs(luma - previousLuma) }
                previousLuma = luma
            }
            energies[row] = Float(energySum) / Float(max(sampleCount - 1, 1))
        }
        return ScrollFrameSignature(
            width: width,
            height: height,
            sampleCount: sampleCount,
            rows: rows,
            rowEnergies: energies
        )
    }

    private static func renderDownsampledRGBA(from image: CGImage, sampleCount: Int, height: Int) -> [UInt8]? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bytesPerRow = sampleCount * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &rgba,
            width: sampleCount,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: sampleCount, height: height))
        return rgba
    }

    /// Computes truncated mean absolute error between two rows (ignoring the top 10% most different samples to tolerate
    /// cursor blinking and local badges).
    /// Tracks the largest differences in a small fixed array, avoiding heap allocation and full sorting on every
    /// comparison.
    func trimmedRowDiff(rowA: Int, other: ScrollFrameSignature, rowB: Int) -> Float {
        guard sampleCount == other.sampleCount else { return 255 }
        let offsetA = rowA * sampleCount
        let offsetB = rowB * sampleCount
        let discardCount = sampleCount / 10
        var totalSum = 0

        if discardCount <= 0 {
            for idx in 0 ..< sampleCount {
                totalSum += abs(Int(rows[offsetA + idx]) - Int(other.rows[offsetB + idx]))
            }
            return Float(totalSum) / Float(max(sampleCount, 1))
        }

        var topDiffs = [Int](repeating: 0, count: discardCount)
        var minTop = 0
        var minTopIdx = 0
        for idx in 0 ..< sampleCount {
            let diff = abs(Int(rows[offsetA + idx]) - Int(other.rows[offsetB + idx]))
            totalSum += diff
            if diff > minTop {
                topDiffs[minTopIdx] = diff
                var nextMin = topDiffs[0]
                var nextIdx = 0
                for pos in 1 ..< discardCount where topDiffs[pos] < nextMin {
                    nextMin = topDiffs[pos]
                    nextIdx = pos
                }
                minTop = nextMin
                minTopIdx = nextIdx
            }
        }
        var trimmedSum = totalSum
        for val in topDiffs {
            trimmedSum -= val
        }
        let keepCount = max(1, sampleCount - discardCount)
        return Float(max(trimmedSum, 0)) / Float(keepCount)
    }
}
