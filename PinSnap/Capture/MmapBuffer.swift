import CoreGraphics
import Darwin
import Foundation

/// Ref-counted anonymous mmap reservation. Physical pages commit lazily on write and never realloc.
/// Safe to share across threads for immutable reads once `isSealed` is set; writes happen only before sealing
/// on the owning serial pipeline queue (or into a fresh COW buffer).
final class MmapBuffer: @unchecked Sendable {
    /// BGRA layout (little-endian, premultiplied first) shared by zero-copy views and scaled copies.
    private static let bgraBitmapInfo =
        CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

    /// Rectangular BGRA region of the reservation used to build zero-copy images.
    struct ImageRegion: Sendable {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let dataOffset: Int

        var byteLength: Int { bytesPerRow * height }

        func isValid(inReserved reservedByteLength: Int) -> Bool {
            width > 0 && height > 0 && dataOffset >= 0 && dataOffset + byteLength <= reservedByteLength
        }
    }

    let mappingBase: UnsafeMutableRawPointer
    private(set) var reservedByteLength: Int
    var usedByteLength: Int = 0
    private(set) var isSealed = false

    init?(byteCount: Int) {
        let pageSize = Int(getpagesize())
        let rounded = ((byteCount + pageSize - 1) / pageSize) * pageSize
        guard rounded > 0 else { return nil }
        let result = mmap(nil, rounded, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
        guard let address = result, address != MAP_FAILED else { return nil }
        mappingBase = address
        reservedByteLength = rounded
    }

    deinit {
        munmap(mappingBase, reservedByteLength)
    }

    func markSealed(usedBytes: Int) {
        guard !isSealed else { return }
        usedByteLength = usedBytes
        isSealed = true
        // Release unused tail pages when most of the reservation was never touched, so long-lived pins do not
        // keep oversized virtual reservations around. Always unmap by page-aligned offsets and keep mappingBase.
        let pageSize = Int(getpagesize())
        let keepBytes = ((usedBytes + pageSize - 1) / pageSize) * pageSize
        if keepBytes < reservedByteLength / 2, keepBytes < reservedByteLength {
            let tailLength = reservedByteLength - keepBytes
            let tailPointer = mappingBase.advanced(by: keepBytes)
            if munmap(tailPointer, tailLength) == 0 {
                reservedByteLength = keepBytes
            }
        }
    }

    /// Builds a zero-copy CGImage over `bytesPerRow * height` bytes starting at `dataOffset` (must be within
    /// reservedByteLength) and seals this buffer; the retained handle is released via `CGDataProvider` after the
    /// last CGImage reference dies. Every call seals (idempotent on already-sealed buffers); use `renderScaledCopy`
    /// for non-sealing reads.
    func makeZeroCopyImage(
        width: Int,
        height: Int,
        bytesPerRow: Int,
        dataOffset: Int,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let region = ImageRegion(width: width, height: height, bytesPerRow: bytesPerRow, dataOffset: dataOffset)
        guard region.isValid(inReserved: reservedByteLength) else { return nil }
        markSealed(usedBytes: region.dataOffset + region.byteLength)
        return makeViewImage(region: region, colorSpace: colorSpace)
    }

    /// Renders a region of this buffer into an independent scaled bitmap without sealing the buffer. The transient
    /// zero-copy view never escapes this call, so the buffer may keep receiving writes afterwards (serialized on the
    /// owning pipeline queue), and the returned image is always an independent copy. This is the only sanctioned way
    /// to image an unsealed buffer.
    func renderScaledCopy(
        source: ImageRegion,
        targetWidth: Int,
        targetHeight: Int,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        guard source.isValid(inReserved: reservedByteLength),
              targetWidth > 0, targetHeight > 0,
              let view = makeViewImage(region: source, colorSpace: colorSpace),
              let context = CGContext(
                  data: nil,
                  width: targetWidth,
                  height: targetHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: Self.bgraBitmapInfo)
              ) else { return nil }
        context.interpolationQuality = .low
        context.draw(view, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage()
    }

    private func makeViewImage(region: ImageRegion, colorSpace: CGColorSpace) -> CGImage? {
        guard let provider = Self.makeDirectProvider(
            buffer: self,
            dataOffset: region.dataOffset,
            byteLength: region.byteLength
        ) else {
            return nil
        }
        return CGImage(
            width: region.width,
            height: region.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: region.bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: Self.bgraBitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private static func makeDirectProvider(
        buffer: MmapBuffer,
        dataOffset: Int,
        byteLength: Int
    ) -> CGDataProvider? {
        let handle = MmapImageHandle(buffer: buffer, dataOffset: dataOffset, byteLength: byteLength)
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0,
            getBytePointer: { info -> UnsafeRawPointer? in
                guard let info else { return nil }
                let handle = Unmanaged<MmapImageHandle>.fromOpaque(info).takeUnretainedValue()
                return UnsafeRawPointer(handle.buffer.mappingBase.advanced(by: handle.dataOffset))
            },
            releaseBytePointer: nil,
            getBytesAtPosition: { info, outBytes, offset, count -> Int in
                guard let info, count > 0 else { return 0 }
                let handle = Unmanaged<MmapImageHandle>.fromOpaque(info).takeUnretainedValue()
                let position = Int(offset)
                guard position >= 0, position < handle.byteLength else { return 0 }
                let readable = min(count, handle.byteLength - position)
                outBytes.copyMemory(
                    from: UnsafeRawPointer(handle.buffer.mappingBase.advanced(by: handle.dataOffset + position)),
                    byteCount: readable
                )
                return readable
            },
            releaseInfo: { info in
                if let info {
                    Unmanaged<MmapImageHandle>.fromOpaque(info).release()
                }
            }
        )
        return CGDataProvider(
            directInfo: Unmanaged.passRetained(handle).toOpaque(),
            size: Int64(byteLength),
            callbacks: &callbacks
        )
    }
}

private final class MmapImageHandle {
    let buffer: MmapBuffer
    let dataOffset: Int
    let byteLength: Int

    init(buffer: MmapBuffer, dataOffset: Int, byteLength: Int) {
        self.buffer = buffer
        self.dataOffset = dataOffset
        self.byteLength = byteLength
    }
}
