import CoreGraphics
import Foundation

/// 纯垂直滚动拼接引擎（离线确定性算法，不依赖 AppKit）。
/// - 通过 `lastFrameSignature` 前沿（high-water mark）防止轻微向上回滚产生重复切片。
/// - 优先识别有结构特征的固定顶栏/底栏，避免 3%–8% 矮栏在全帧匹配下被误吞。
struct ScrollStitcher: Sendable {
    struct ShiftMatch: Equatable {
        let shift: Int
        let score: Float
        let stickyTop: Int
        let stickyBottom: Int
    }

    let limits: ScrollStitchLimits
    private(set) var imageWidth = 0
    private(set) var frameCount = 0
    private(set) var totalHeight = 0
    private(set) var bodyHeight = 0
    private(set) var lockedTopHeight = 0
    private(set) var lockedBottomHeight = 0
    private(set) var hasConfirmedScroll = false
    private(set) var isLimitReached = false
    var lockedScrollbarBand: Range<Int>?

    var baseSlice: CGImage?
    var bodySlices: [CGImage] = []
    private var footerSlice: CGImage?
    private var lastFrameSignature: ScrollFrameSignature?
    var prevRightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    var pendingScrollbarCandidate: (band: Range<Int>, hits: Int)?
    private var lastFrameHeight = 0
    var colorSpace: CGColorSpace?

    static let staticRowThreshold: Float = 2.0
    static let maxMatchMAD: Float = 7.5
    static let minMeanRowEnergy: Float = 0.6
    private static let maxUnmergedSlices = 24
    static let requiredScrollbarConfirmations = 2

    init(limits: ScrollStitchLimits = .default) {
        self.limits = limits
    }

    var effectiveMaxHeight: Int {
        guard imageWidth > 0 else { return limits.maxHeightPixels }
        let pixelCapHeight = limits.maxTotalPixels / max(imageWidth, 1)
        return max(1, min(limits.maxHeightPixels, pixelCapHeight))
    }

    /// 在用户确认后，以当前屏幕帧作为新的位移参考，但不改变已拼接结果。
    /// 用于“滚动过快”暂停后的显式恢复，避免继续拿断档前的旧帧做匹配。
    mutating func rebaseReference(to image: CGImage) -> Bool {
        guard imageWidth > 0, image.width == imageWidth, image.height == lastFrameHeight,
              let signature = ScrollFrameSignature.build(from: image) else { return false }
        lastFrameSignature = signature
        prevRightEdge = ScrollScrollbarMasker.captureRightEdge(from: image)
        return true
    }

    mutating func reset() {
        imageWidth = 0
        frameCount = 0
        totalHeight = 0
        bodyHeight = 0
        lockedTopHeight = 0
        lockedBottomHeight = 0
        hasConfirmedScroll = false
        isLimitReached = false
        lockedScrollbarBand = nil
        pendingScrollbarCandidate = nil
        baseSlice = nil
        bodySlices.removeAll()
        footerSlice = nil
        lastFrameSignature = nil
        prevRightEdge = nil
        lastFrameHeight = 0
        colorSpace = nil
    }

    mutating func appendFrame(_ image: CGImage) -> ScrollStitchStatus {
        guard let signature = ScrollFrameSignature.build(from: image) else {
            return .invalidFrame
        }
        guard let prevSignature = lastFrameSignature, baseSlice != nil else {
            return initialize(with: image, signature: signature)
        }
        if isLimitReached {
            return .limitReached(totalHeight: totalHeight)
        }
        guard image.width == imageWidth else { return .widthMismatch }
        guard image.height == lastFrameHeight else { return .invalidFrame }
        if isFrameUnchanged(prev: prevSignature, curr: signature) { return .unchanged }

        guard let match = findBestDownwardShift(prev: prevSignature, curr: signature) else {
            if hasUpwardMatch(prev: prevSignature, curr: signature) {
                return .scrolledUp
            }
            if hasTinyShiftMatch(prev: prevSignature, curr: signature) {
                // 1–3 px 极小慢速位移暂存前沿，待累计位移 >= minShiftPixels 后精准合并。
                return .unchanged
            }
            return .noOverlap
        }
        return commitDownwardMatch(match, image: image, signature: signature)
    }

    private mutating func initialize(with image: CGImage, signature: ScrollFrameSignature) -> ScrollStitchStatus {
        imageWidth = image.width
        colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        baseSlice = image
        bodySlices = []
        footerSlice = nil
        lockedScrollbarBand = nil
        pendingScrollbarCandidate = nil
        lastFrameSignature = signature
        prevRightEdge = ScrollScrollbarMasker.captureRightEdge(from: image)
        lastFrameHeight = image.height
        bodyHeight = image.height
        totalHeight = image.height
        frameCount = 1
        if totalHeight >= effectiveMaxHeight {
            isLimitReached = true
        }
        return .initialized(height: totalHeight)
    }

    private mutating func commitDownwardMatch(
        _ match: ShiftMatch,
        image: CGImage,
        signature: ScrollFrameSignature
    ) -> ScrollStitchStatus {
        updateStickyBarLocks(for: match)
        let currRightEdge = ScrollScrollbarMasker.captureRightEdge(from: image)
        updateScrollbarBand(currRightEdge: currRightEdge, match: match)

        let remainingBudget = max(0, effectiveMaxHeight - totalHeight)
        guard remainingBudget > 0 else {
            isLimitReached = true
            return .limitReached(totalHeight: totalHeight)
        }

        let appendHeight = min(match.shift, remainingBudget)
        let stripTopY = image.height - lockedBottomHeight - match.shift
        guard stripTopY >= 0,
              stripTopY + appendHeight <= image.height,
              let rawStrip = cropRows(from: image, topY: stripTopY, height: appendHeight)
        else {
            return .invalidFrame
        }
        var strip = rawStrip
        if let band = lockedScrollbarBand, ScrollScrollbarMasker.hasVisibleBandContent(in: rawStrip, band: band) {
            strip = ScrollScrollbarMasker.maskBand(in: rawStrip, band: band, colorSpace: colorSpace)
        }

        bodySlices.append(strip)
        bodyHeight += appendHeight
        if lockedBottomHeight > 0 {
            footerSlice = cropRows(
                from: image,
                topY: image.height - lockedBottomHeight,
                height: lockedBottomHeight
            )
        } else {
            footerSlice = nil
        }
        if bodySlices.count > Self.maxUnmergedSlices {
            coalesceBodySlices()
        }
        totalHeight = bodyHeight + (footerSlice?.height ?? 0)
        lastFrameSignature = signature
        prevRightEdge = currRightEdge
        lastFrameHeight = image.height
        frameCount += 1

        if appendHeight < match.shift || totalHeight >= effectiveMaxHeight {
            isLimitReached = true
            return .limitReached(totalHeight: totalHeight)
        }
        return .appended(deltaHeight: appendHeight, totalHeight: totalHeight)
    }

    private mutating func updateStickyBarLocks(for match: ShiftMatch) {
        guard !hasConfirmedScroll else { return }
        // 首次确认有效向下位移后锁定顶/底栏高度，后续帧保持接缝坐标连续，避免底栏局部变化引起丢帧或超限。
        hasConfirmedScroll = true
        lockedTopHeight = match.stickyTop
        lockedBottomHeight = match.stickyBottom
        if lockedBottomHeight > 0, let originalBase = baseSlice, originalBase.height > lockedBottomHeight {
            let keepHeight = originalBase.height - lockedBottomHeight
            baseSlice = cropRows(from: originalBase, topY: 0, height: keepHeight) ?? originalBase
            bodyHeight = keepHeight
        }
    }

    private mutating func coalesceBodySlices() {
        guard let merged = mergeSlices(bodySlices) else { return }
        bodySlices = [merged]
    }

    /// 合成完整分辨率的长截图。
    func renderStitchedImage() -> CGImage? {
        guard let baseSlice, imageWidth > 0, totalHeight > 0 else { return nil }
        guard !bodySlices.isEmpty || footerSlice != nil else { return baseSlice }
        guard let context = makeContext(width: imageWidth, height: totalHeight) else { return nil }

        var currentTopY = 0
        drawSlice(baseSlice, atTopY: currentTopY, totalHeight: totalHeight, in: context)
        currentTopY += baseSlice.height

        for slice in bodySlices {
            drawSlice(slice, atTopY: currentTopY, totalHeight: totalHeight, in: context)
            currentTopY += slice.height
        }
        if let footerSlice {
            drawSlice(footerSlice, atTopY: currentTopY, totalHeight: totalHeight, in: context)
        }
        return context.makeImage()
    }

    /// 生成供实时预览面板显示的轻量缩略图，避免每次更新重绘超大图。
    func renderThumbnail(maxPixelWidth: Int = 240, maxPixelHeight: Int = 640) -> CGImage? {
        guard let baseSlice, imageWidth > 0, totalHeight > 0 else { return nil }
        let scale = min(
            1.0,
            CGFloat(max(maxPixelWidth, 1)) / CGFloat(imageWidth),
            CGFloat(max(maxPixelHeight, 1)) / CGFloat(totalHeight)
        )
        let thumbW = max(1, Int((CGFloat(imageWidth) * scale).rounded()))
        let thumbH = max(1, Int((CGFloat(totalHeight) * scale).rounded()))
        guard let context = makeContext(width: thumbW, height: thumbH) else { return nil }
        context.interpolationQuality = .low

        let yScale = CGFloat(thumbH) / CGFloat(totalHeight)
        var currentTopY: CGFloat = 0

        let drawScaled: (CGImage) -> Void = { slice in
            let sliceH = CGFloat(slice.height) * yScale
            let cgY = CGFloat(thumbH) - currentTopY - sliceH
            context.draw(slice, in: CGRect(x: 0, y: cgY, width: CGFloat(thumbW), height: sliceH))
            currentTopY += sliceH
        }
        drawScaled(baseSlice)
        for slice in bodySlices {
            drawScaled(slice)
        }
        if let footerSlice {
            drawScaled(footerSlice)
        }
        return context.makeImage()
    }

    private func mergeSlices(_ slices: [CGImage]) -> CGImage? {
        guard !slices.isEmpty else { return nil }
        let sumHeight = slices.reduce(0) { $0 + $1.height }
        guard sumHeight > 0, let context = makeContext(width: imageWidth, height: sumHeight) else { return nil }
        var currentTopY = 0
        for slice in slices {
            drawSlice(slice, atTopY: currentTopY, totalHeight: sumHeight, in: context)
            currentTopY += slice.height
        }
        return context.makeImage()
    }

    private func cropRows(from image: CGImage, topY: Int, height: Int) -> CGImage? {
        guard height > 0, topY >= 0, topY + height <= image.height else { return nil }
        let rect = CGRect(x: 0, y: topY, width: image.width, height: height)
        return RenderEngine.renderCrop(image: image, pixelRect: rect)
    }

    private func drawSlice(_ slice: CGImage, atTopY topY: Int, totalHeight: Int, in context: CGContext) {
        let cgY = totalHeight - topY - slice.height
        context.draw(slice, in: CGRect(x: 0, y: cgY, width: slice.width, height: slice.height))
    }

    private func makeContext(width: Int, height: Int) -> CGContext? {
        let space = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: bitmapInfo
        )
    }
}
