import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

/// Counterexample tests for the `MmapBuffer` seal contract: external image reads either seal the buffer
/// (`makeZeroCopyImage`) or produce an independent bitmap without exposing an unsealed zero-copy view
/// (`renderScaledCopy`).
struct ScrollMmapBufferTests {
    private let width = 4
    private let height = 4
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private var bytesPerRow: Int { width * 4 }

    /// Writes a BGRA sentinel (blue varies per call) directly into the reservation.
    private func fillBuffer(_ buffer: MmapBuffer, blue: UInt8) {
        let base = buffer.mappingBase
        for offset in stride(from: 0, to: bytesPerRow * height, by: 4) {
            let pixel = base.advanced(by: offset)
            pixel.storeBytes(of: blue, as: UInt8.self)
            pixel.advanced(by: 1).storeBytes(of: UInt8(0x40), as: UInt8.self)
            pixel.advanced(by: 2).storeBytes(of: UInt8(0x80), as: UInt8.self)
            pixel.advanced(by: 3).storeBytes(of: UInt8(255), as: UInt8.self)
        }
    }

    private func renderCopy(_ buffer: MmapBuffer) throws -> CGImage {
        try unwrapScrollRequired(buffer.renderScaledCopy(
            source: MmapBuffer.ImageRegion(
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                dataOffset: 0
            ),
            targetWidth: width,
            targetHeight: height,
            colorSpace: colorSpace
        ))
    }

    @Test("makeZeroCopyImage always seals; renderScaledCopy never seals and returns write-independent bitmaps")
    func scaledCopyStaysUnsealedAndIndependent() throws {
        let buffer = try unwrapScrollRequired(MmapBuffer(byteCount: bytesPerRow * height))
        fillBuffer(buffer, blue: 0x10)

        let copy = try renderCopy(buffer)
        let copyBytes = readRGBABytes(of: copy)
        #expect(!buffer.isSealed)
        #expect(
            rgbaPixel(copyBytes, width: width, col: 1, row: 2)
                == ScrollTestPixel(red: 0x80, green: 0x40, blue: 0x10, alpha: 255)
        )

        // Later writes never mutate the already-returned independent bitmap.
        fillBuffer(buffer, blue: 0xF0)
        #expect(readRGBABytes(of: copy) == copyBytes)

        // makeZeroCopyImage always seals; the sealed view reads the updated pixels.
        let sealedImage = try unwrapScrollRequired(buffer.makeZeroCopyImage(
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            dataOffset: 0,
            colorSpace: colorSpace
        ))
        #expect(buffer.isSealed)
        #expect(
            rgbaPixel(readRGBABytes(of: sealedImage), width: width, col: 3, row: 0)
                == ScrollTestPixel(red: 0x80, green: 0x40, blue: 0xF0, alpha: 255)
        )
    }

    @Test("renderScaledCopy serves sealed buffers unchanged and rejects regions beyond the reservation")
    func scaledCopyOnSealedBufferAndBounds() throws {
        let buffer = try unwrapScrollRequired(MmapBuffer(byteCount: bytesPerRow * height))
        fillBuffer(buffer, blue: 0x10)
        _ = try unwrapScrollRequired(buffer.makeZeroCopyImage(
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            dataOffset: 0,
            colorSpace: colorSpace
        ))

        // Sealed buffers still render scaled copies (Done-again preview path) without changing the seal state.
        let sealedCopy = try renderCopy(buffer)
        #expect(buffer.isSealed)
        #expect(rgbaPixel(readRGBABytes(of: sealedCopy), width: width, col: 0, row: 0)?.blue == 0x10)

        // Regions beyond the reservation are rejected instead of reading out of bounds.
        let overflow = buffer.renderScaledCopy(
            source: MmapBuffer.ImageRegion(
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                dataOffset: buffer.reservedByteLength
            ),
            targetWidth: width,
            targetHeight: height,
            colorSpace: colorSpace
        )
        #expect(overflow == nil)

        // Non-positive target dimensions are rejected as well.
        let invalidTarget = buffer.renderScaledCopy(
            source: MmapBuffer.ImageRegion(
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                dataOffset: 0
            ),
            targetWidth: 0,
            targetHeight: height,
            colorSpace: colorSpace
        )
        #expect(invalidTarget == nil)
    }
}
