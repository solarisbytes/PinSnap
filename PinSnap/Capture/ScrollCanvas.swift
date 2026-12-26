import CoreGraphics
import Foundation

/// Contiguous BGRA canvas backed by a single anonymous mmap reservation. Newly revealed rows copy directly from
/// `PixelFrameView` (or a tiny tentative strip buffer) without intermediate slices or full-image redraws.
struct ScrollCanvas {
    let width: Int
    let viewportHeight: Int
    let bytesPerRow: Int
    let colorSpace: CGColorSpace
    let effectiveMaxHeight: Int

    private(set) var buffer: MmapBuffer
    /// Injection point for counterexample tests simulating reservation allocation failure during COW.
    var mmapFactory: (Int) -> MmapBuffer? = { MmapBuffer(byteCount: $0) }
    var anchorRow = 0
    private(set) var totalHeight = 0
    private(set) var lockedTopHeight = 0
    private(set) var lockedBottomHeight = 0
    private(set) var isLimitReached = false

    var lockedScrollbarBand: Range<Int>?
    var pendingScrollbarCandidate: (band: Range<Int>, hits: Int)?
    var prevRightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    var pendingBandRows = Set<Int>()
    private var hasLockedSticky = false

    static func effectiveMaxHeight(width: Int, limits: ScrollStitchLimits) -> Int {
        guard width > 0 else { return 0 }
        let pixelCapHeight = max(1, limits.maxTotalPixels / width)
        return max(1, min(limits.maxHeightPixels, pixelCapHeight))
    }

    init?(width: Int, viewportHeight: Int, colorSpace: CGColorSpace, limits: ScrollStitchLimits) {
        guard width > 0, viewportHeight > 0 else { return nil }
        self.width = width
        self.viewportHeight = viewportHeight
        self.colorSpace = colorSpace
        effectiveMaxHeight = Self.effectiveMaxHeight(width: width, limits: limits)
        bytesPerRow = width * 4
        guard let mmap = MmapBuffer(byteCount: effectiveMaxHeight * width * 4) else { return nil }
        buffer = mmap
    }

    /// Copy-on-write: once a zero-copy CGImage has sealed the buffer, later writes (e.g. Continue) use a fresh mapping.
    /// Never returns true with a sealed buffer: callers must abort writes if COW allocation fails.
    @discardableResult
    mutating func ensureWritable() -> Bool {
        guard buffer.isSealed else { return true }
        guard let fresh = mmapFactory(effectiveMaxHeight * bytesPerRow) else { return false }
        let byteCount = totalHeight * bytesPerRow
        if byteCount > 0 {
            fresh.mappingBase.copyMemory(
                from: buffer.mappingBase.advanced(by: anchorRow * bytesPerRow),
                byteCount: byteCount
            )
        }
        fresh.usedByteLength = byteCount
        buffer = fresh
        anchorRow = 0
        return !buffer.isSealed
    }

    mutating func initializeFirstFrame(view: PixelFrameView, rightEdge: ScrollScrollbarMasker.RightEdgeStrip?) -> Bool {
        guard ensureWritable(), copyRows(
            from: view.baseAddress,
            bytesPerRow: view.bytesPerRow,
            srcRow: 0,
            dstLogicalRow: 0,
            count: viewportHeight
        ) else {
            return false
        }
        totalHeight = min(viewportHeight, effectiveMaxHeight)
        lockedTopHeight = 0
        lockedBottomHeight = 0
        hasLockedSticky = false
        isLimitReached = totalHeight >= effectiveMaxHeight
        resetScrollbarState(prevEdge: rightEdge)
        return true
    }

    mutating func lockStickyIfNeeded(top: Int, bottom: Int) {
        guard !hasLockedSticky else { return }
        hasLockedSticky = true
        lockedTopHeight = max(0, top)
        lockedBottomHeight = max(0, bottom)
    }

    /// Appends `shift` newly revealed rows from `view` and refreshes the latest footer in place.
    mutating func appendDownward(
        view: PixelFrameView,
        shift: Int,
        rightEdge: ScrollScrollbarMasker.RightEdgeStrip?
    ) -> ScrollStitchStatus {
        let previousBodyEnd = totalHeight - lockedBottomHeight
        let footerSource = RawRowSource(
            base: view.baseAddress,
            bytesPerRow: view.bytesPerRow,
            row: viewportHeight - lockedBottomHeight
        )
        let status = appendBlock(
            source: RawRowSource(base: view.baseAddress, bytesPerRow: view.bytesPerRow, row: 0),
            srcRow: viewportHeight - lockedBottomHeight - shift,
            shift: shift,
            footer: footerSource
        )
        let delta = status.deltaOrZero
        if delta > 0 || lockedScrollbarBand != nil {
            updateScrollbarBand(
                currRightEdge: rightEdge,
                shift: shift,
                dstTop: previousBodyEnd,
                appendHeight: delta,
                view: view
            )
        }
        prevRightEdge = rightEdge
        return status
    }

    /// Appends a pre-copied contiguous block of `shift` body rows followed by footer rows (used to flush tentative
    /// frames).
    mutating func appendCopiedBlock(_ block: [UInt8], shift: Int, footerHeight: Int) -> ScrollStitchStatus {
        let srcRowCount = shift + footerHeight
        guard block.count >= srcRowCount * bytesPerRow else { return .invalidFrame }
        let status = block.withUnsafeBytes { raw -> ScrollStitchStatus in
            guard let base = raw.baseAddress else { return .invalidFrame }
            return appendBlock(
                source: RawRowSource(base: base, bytesPerRow: bytesPerRow, row: 0),
                srcRow: 0,
                shift: shift,
                footer: footerHeight > 0 ? RawRowSource(base: base, bytesPerRow: bytesPerRow, row: shift) : nil
            )
        }
        prevRightEdge = nil
        return status
    }

    /// Resolves any remaining covered scrollbar rows with a strict band-only neighbor median and seals for export.
    mutating func makeUnstyledImage() -> CGImage? {
        guard totalHeight > 0, finalizePendingScrollbarRows() else { return nil }
        return buffer.makeZeroCopyImage(
            width: width,
            height: totalHeight,
            bytesPerRow: bytesPerRow,
            dataOffset: anchorRow * bytesPerRow,
            colorSpace: colorSpace
        )
    }

    /// Fixed width-fit scale anchored at the bottom, returning an independent small bitmap (never a view of mmap).
    mutating func renderPreviewThumbnail(maxPixelWidth: Int = 440, maxPixelHeight: Int = 420) -> CGImage? {
        guard totalHeight > 0, width > 0 else { return nil }
        let scale = min(1.0, CGFloat(maxPixelWidth) / CGFloat(width))
        let thumbW = max(1, Int((CGFloat(width) * scale).rounded()))
        let thumbH = min(maxPixelHeight, max(1, Int((CGFloat(totalHeight) * scale).rounded())))
        let windowRows = min(totalHeight, max(1, Int((CGFloat(thumbH) / scale).rounded(.up))))
        let windowStartLogical = totalHeight - windowRows
        guard let windowImage = buffer.makeZeroCopyImage(
            width: width,
            height: windowRows,
            bytesPerRow: bytesPerRow,
            dataOffset: (anchorRow + windowStartLogical) * bytesPerRow,
            colorSpace: colorSpace,
            seal: false
        ) else { return nil }

        return PerformanceSignpost.measure("ScrollPreviewThumbnail") {
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let context = CGContext(
                data: nil,
                width: thumbW,
                height: thumbH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return nil }
            context.interpolationQuality = .low
            context.draw(windowImage, in: CGRect(x: 0, y: 0, width: thumbW, height: thumbH))
            return context.makeImage()
        }
    }

    struct RawRowSource {
        let base: UnsafeRawPointer
        let bytesPerRow: Int
        let row: Int
    }

    private mutating func appendBlock(
        source: RawRowSource,
        srcRow: Int,
        shift: Int,
        footer: RawRowSource?
    ) -> ScrollStitchStatus {
        guard ensureWritable() else { return .allocationFailed }
        let remainingBudget = max(0, effectiveMaxHeight - totalHeight)
        guard remainingBudget > 0 else {
            isLimitReached = true
            return .limitReached(totalHeight: totalHeight)
        }
        let appendHeight = min(shift, remainingBudget)
        guard appendHeight > 0, srcRow >= 0, srcRow + appendHeight <= viewportHeight else {
            return .invalidFrame
        }
        let dstTop = totalHeight - lockedBottomHeight
        guard copyRows(
            from: source.base,
            bytesPerRow: source.bytesPerRow,
            srcRow: srcRow,
            dstLogicalRow: dstTop,
            count: appendHeight
        ) else { return .invalidFrame }

        let bottom = lockedBottomHeight
        if bottom > 0, let footer {
            guard copyRows(
                from: footer.base,
                bytesPerRow: footer.bytesPerRow,
                srcRow: footer.row,
                dstLogicalRow: dstTop + appendHeight,
                count: bottom
            ) else { return .invalidFrame }
        }
        totalHeight = dstTop + appendHeight + bottom
        if appendHeight < shift || totalHeight >= effectiveMaxHeight {
            isLimitReached = true
            return .limitReached(totalHeight: totalHeight)
        }
        return .appended(deltaHeight: appendHeight, totalHeight: totalHeight)
    }

    private func copyRows(
        from srcBase: UnsafeRawPointer,
        bytesPerRow srcStride: Int,
        srcRow: Int,
        dstLogicalRow: Int,
        count: Int
    ) -> Bool {
        guard count > 0, dstLogicalRow >= 0,
              anchorRow + dstLogicalRow + count <= buffer.reservedByteLength / bytesPerRow else { return count == 0 }
        let dstStart = buffer.mappingBase.advanced(by: (anchorRow + dstLogicalRow) * bytesPerRow)
        for idx in 0 ..< count {
            let src = srcBase.advanced(by: (srcRow + idx) * srcStride)
            let dst = dstStart.advanced(by: idx * bytesPerRow)
            dst.copyMemory(from: src, byteCount: bytesPerRow)
        }
        return true
    }
}

private extension ScrollStitchStatus {
    var deltaOrZero: Int {
        if case let .appended(delta, _) = self { return delta }
        return 0
    }
}
