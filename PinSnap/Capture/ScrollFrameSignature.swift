import CoreGraphics
import CoreVideo
import Foundation

/// Grayscale row signature sampled directly from a scoped BGRA `PixelFrameView` (no image draw, no full-frame pixel
/// allocation). Luma weights R*77 + G*150 + B*29 read explicit BGRA byte offsets [B, G, R, A].
struct ScrollFrameSignature: Sendable {
    static let gridRowBlockHeight = 8
    static let defaultSampleColumns = 128

    let width: Int
    let height: Int
    let sampleCount: Int
    let rows: [UInt8]
    let rowEnergies: [Float]

    init?(view: PixelFrameView, maxSamples: Int = defaultSampleColumns) {
        guard view.pixelFormat == kCVPixelFormatType_32BGRA else { return nil }
        let width = view.width
        let height = view.height
        guard width >= 2, height >= 8, view.bytesPerRow >= width * 4 else { return nil }

        self.width = width
        self.height = height
        let sampleCount = min(width, max(8, maxSamples))
        self.sampleCount = sampleCount
        var rows = [UInt8](repeating: 0, count: height * sampleCount)
        var energies = [Float](repeating: 0, count: height)
        let base = view.baseAddress

        for row in 0 ..< height {
            let rowPointer = base.advanced(by: row * view.bytesPerRow)
            let dstOffset = row * sampleCount
            var energySum = 0
            var previousLuma = 0
            for col in 0 ..< sampleCount {
                let sampleX = (col * 2 + 1) * width / (2 * sampleCount)
                let px = rowPointer.advanced(by: sampleX * 4)
                let blue = Int(px.load(fromByteOffset: 0, as: UInt8.self))
                let green = Int(px.load(fromByteOffset: 1, as: UInt8.self))
                let red = Int(px.load(fromByteOffset: 2, as: UInt8.self))
                let luma = (red * 77 + green * 150 + blue * 29) >> 8
                rows[dstOffset + col] = UInt8(luma)
                if col > 0 { energySum += abs(luma - previousLuma) }
                previousLuma = luma
            }
            energies[row] = Float(energySum) / Float(max(sampleCount - 1, 1))
        }
        self.rows = rows
        rowEnergies = energies
    }

    /// Computes trimmed mean absolute error between two rows (ignoring top 10% differing samples).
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
