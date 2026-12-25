import CoreGraphics
import Foundation

enum FileCopyOutcome: Equatable, Sendable {
    case written
    case superseded
    case encodeFailed
    case writeFailed
    case cancelled
}

/// Shared "copy as file object" service for screenshots, pin re-annotation, code cards, and scroll captures.
/// Handles pasteboard changeCount snapshots, temporary PNG cleanup, cancellation generations, and fallback checks after
/// the setting is disabled.
@MainActor
final class ImageFileCopyService {
    private let pasteboardService: PasteboardService
    private var generation: UInt64 = 0
    private var activeWriterTask: Task<URL?, Never>?
    var temporaryPNGWriter: (@MainActor (CGImage) async -> URL?)?

    init(pasteboardService: PasteboardService) {
        self.pasteboardService = pasteboardService
    }

    func copyAsFile(
        _ image: CGImage,
        writer: (@MainActor (CGImage) async -> URL?)? = nil,
        shouldCommit: @escaping @MainActor () -> Bool = { true }
    ) async -> FileCopyOutcome {
        generation &+= 1
        let requestID = generation
        activeWriterTask?.cancel()
        let expectedChangeCount = pasteboardService.changeCount
        let write: @MainActor (CGImage) async -> URL? = if let writer {
            writer
        } else if let temporaryPNGWriter {
            temporaryPNGWriter
        } else {
            { [pasteboardService] image in
                await pasteboardService.writeTemporaryPNGAsync(image)
            }
        }
        let writerTask = Task { @MainActor in
            await write(image)
        }
        activeWriterTask = writerTask
        let url = await withTaskCancellationHandler {
            await writerTask.value
        } onCancel: {
            writerTask.cancel()
        }
        if generation == requestID {
            activeWriterTask = nil
        }
        guard !Task.isCancelled, generation == requestID, shouldCommit() else {
            if let url {
                pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            }
            return .cancelled
        }
        guard let url else { return .encodeFailed }
        switch pasteboardService.writeImageFileURLIfUnchanged(url, expectedChangeCount: expectedChangeCount) {
        case .written:
            return .written
        case .superseded:
            pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            return .superseded
        case .failed:
            pasteboardService.tempFileStore.removeTemporaryPNG(at: url)
            return .writeFailed
        }
    }

    func cancelAll() {
        generation &+= 1
        activeWriterTask?.cancel()
        activeWriterTask = nil
    }
}
