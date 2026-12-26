import CoreGraphics
import Darwin
import Foundation

/// Ref-counted anonymous mmap reservation. Physical pages commit lazily on write and never realloc.
/// Safe to share across threads for immutable reads once `isSealed` is set; writes happen only before sealing
/// on the owning serial pipeline queue (or into a fresh COW buffer).
final class MmapBuffer: @unchecked Sendable {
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

    /// Builds a zero-copy CGImage over `byteLength` bytes starting at `dataOffset` (must be < reservedByteLength).
    /// Seals this buffer; the retained handle is released via `CGDataProvider` after the last CGImage reference dies.
    func makeZeroCopyImage(
        width: Int,
        height: Int,
        bytesPerRow: Int,
        dataOffset: Int,
        colorSpace: CGColorSpace,
        seal: Bool = true
    ) -> CGImage? {
        let byteLength = bytesPerRow * height
        guard width > 0, height > 0, dataOffset >= 0, dataOffset + byteLength <= reservedByteLength else {
            return nil
        }
        if seal {
            markSealed(usedBytes: dataOffset + byteLength)
        }
        guard let provider = Self.makeDirectProvider(buffer: self, dataOffset: dataOffset, byteLength: byteLength)
        else {
            return nil
        }
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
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
