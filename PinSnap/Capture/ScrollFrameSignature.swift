import CoreGraphics
import Foundation

/// 滚动长截图安全上限配置，防止 Retina 超长图导致内存暴涨或导出卡顿。
struct ScrollStitchLimits: Equatable, Sendable {
    var maxHeightPixels: Int
    var maxTotalPixels: Int
    var minShiftPixels: Int
    var minOverlapFraction: CGFloat
    var maxOverlapSearchPixels: Int

    static let `default` = ScrollStitchLimits(
        maxHeightPixels: 16384,
        // 约 128 MB 的未压缩 RGBA 像素预算，为最终合成、样式叠加和导出峰值留出余量。
        maxTotalPixels: 32_000_000,
        minShiftPixels: 4,
        minOverlapFraction: 0.12,
        maxOverlapSearchPixels: 160
    )

    static let oversizedClipboardHeight = 8000
}

/// 单帧拼接结果。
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

/// 单帧灰度行特征，用于快速垂直位移检测、静止帧去重及固定顶/底栏识别。
/// 直接将源图绘制到下采样缓冲，避免每帧分配整幅 RGBA 像素数组。
struct ScrollFrameSignature: Sendable {
    let width: Int
    let height: Int
    let sampleCount: Int
    let rows: [UInt8] // height * sampleCount
    let rowEnergies: [Float] // 每行相邻采样点的平均梯度，用于过滤纯色空白行误匹配

    static func build(from image: CGImage, maxSamples: Int = 96) -> ScrollFrameSignature? {
        let width = image.width
        let height = image.height
        guard width >= 2, height >= 8 else { return nil }

        // 若宽度足够，略过最右侧滚动条区域（约 4.5%，上限 36px 覆盖 2x Retina 滚动条），避免滑块影响内容对齐。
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

    /// 计算两行间的截断平均绝对误差（忽略差异最大的前 10% 采样点，容忍光标闪烁与局部徽章）。
    /// 使用固定小数组追踪最大差异值，避免每次比较产生堆分配与完整排序。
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
