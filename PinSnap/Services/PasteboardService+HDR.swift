import AppKit
import CoreGraphics
import UniformTypeIdentifiers

extension PasteboardService {
    /// Encodes both HEIC HDR and SDR PNG data off the main thread before touching the pasteboard, then writes one
    /// truthful multi-type NSPasteboardItem. Encoding failure or cancellation leaves clipboard untouched.
    func writeHDRAndSDRImages(
        hdrImage: CGImage,
        sdrImage: CGImage,
        heicEncoder: @escaping @Sendable (CGImage) throws -> Data = { try ImageExportEncoder.encodeHDRHEIC($0) },
        pngEncoder: @escaping @Sendable (CGImage) throws -> Data = {
            try ImageExportEncoder.encode($0, format: .png)
        },
        expectedChangeCount: Int? = nil,
        shouldCommit: @escaping @MainActor () -> Bool = { true },
        writeItem: (@MainActor (NSPasteboardItem) -> Bool)? = nil
    ) async -> HDRClipboardWriteResult {
        await writeHDRAndSDRImages(
            sdrImage: sdrImage,
            expectedChangeCount: expectedChangeCount,
            heicEncoder: heicEncoder,
            pngEncoder: pngEncoder,
            shouldCommit: shouldCommit,
            writeItem: writeItem,
            hdrImageProvider: { hdrImage }
        )
    }

    /// Lazy HDR provider runs inside the detached encode task so 16F crop/headroom work stays off MainActor.
    func writeHDRAndSDRImages(
        sdrImage: CGImage,
        expectedChangeCount: Int? = nil,
        heicEncoder: @escaping @Sendable (CGImage) throws -> Data = { try ImageExportEncoder.encodeHDRHEIC($0) },
        pngEncoder: @escaping @Sendable (CGImage) throws -> Data = {
            try ImageExportEncoder.encode($0, format: .png)
        },
        shouldCommit: @escaping @MainActor () -> Bool = { true },
        writeItem: (@MainActor (NSPasteboardItem) -> Bool)? = nil,
        hdrImageProvider: @escaping @Sendable () throws -> CGImage
    ) async -> HDRClipboardWriteResult {
        guard sdrImage.width > 0, sdrImage.height > 0 else { return .encodeFailed }
        let encodeTask = Task.detached(priority: .userInitiated) { () throws -> (heic: Data, png: Data) in
            try Task.checkCancellation()
            let hdrImage = try hdrImageProvider()
            try Task.checkCancellation()
            guard hdrImage.width > 0, hdrImage.height > 0 else { throw HDRFrameError.cropFailed }
            let heicData = try heicEncoder(hdrImage)
            try Task.checkCancellation()
            let pngData = try pngEncoder(sdrImage)
            try Task.checkCancellation()
            return (heicData, pngData)
        }
        let blobs: (heic: Data, png: Data)
        do {
            blobs = try await withTaskCancellationHandler {
                try await encodeTask.value
            } onCancel: {
                encodeTask.cancel()
            }
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .encodeFailed
        }
        guard !Task.isCancelled, shouldCommit() else { return .cancelled }
        if let expectedChangeCount, changeCount != expectedChangeCount { return .cancelled }
        let item = NSPasteboardItem()
        item.setData(blobs.heic, forType: NSPasteboard.PasteboardType(UTType.heic.identifier))
        item.setData(blobs.png, forType: NSPasteboard.PasteboardType(UTType.png.identifier))
        let success: Bool
        if let writeItem {
            success = writeItem(item)
        } else {
            pasteboard.clearContents()
            success = pasteboard.writeObjects([item])
        }
        return success ? .written : .writeFailed
    }
}
