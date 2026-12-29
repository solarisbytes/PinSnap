import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum PasteboardPinPayload {
    case image(CGImage)
    case color(hex: String, color: SRGBColor)
    case richText(PinRichTextPayload)
    case text(String)
}

enum PasteboardImageReadError: Error, Equatable {
    case tooLarge
    case undecodable
}

enum PasteboardFileWriteResult {
    case written
    case superseded
    case failed
}

enum HDRClipboardWriteResult: Equatable, Sendable {
    case written
    case encodeFailed
    case writeFailed
    case cancelled
}

@MainActor
final class PasteboardService {
    /// Limits decoded pixels and input bytes for untrusted pasteboard images to prevent decompression bombs from
    /// hanging the main thread or causing OOM.
    nonisolated static let maxImagePixelCount = 40_000_000
    nonisolated static let maxImageDimension = 32768
    nonisolated static let maxImageDataByteCount = 128 * 1024 * 1024
    nonisolated static let maxTextByteCount = 48 * 1024

    let pasteboard: NSPasteboard
    private let changeCountProvider: (() -> Int)?
    let tempFileStore: TempScreenshotFileStore
    private(set) var lastReadErrorMessage: String?
    /// Test seam to simulate pasteboard file-URL write failures/supersession without touching real clipboard.
    var fileURLWriteOverride: ((URL, Int) -> PasteboardFileWriteResult)?

    var changeCount: Int { changeCountProvider?() ?? pasteboard.changeCount }

    init(
        pasteboard: NSPasteboard = .general,
        tempFileStore: TempScreenshotFileStore = TempScreenshotFileStore(),
        changeCountProvider: (() -> Int)? = nil
    ) {
        self.pasteboard = pasteboard
        self.tempFileStore = tempFileStore
        self.changeCountProvider = changeCountProvider
    }

    /// Writes an image using screen point dimensions for NSImage.size so pasting into apps like Preview preserves
    /// physical size.
    @discardableResult
    func writeImage(_ image: CGImage, pointSize: CGSize) -> Bool {
        guard image.width > 0, image.height > 0,
              pointSize.width.isFinite, pointSize.height.isFinite,
              pointSize.width > 0, pointSize.height > 0
        else {
            return false
        }
        pasteboard.clearContents()
        let nsImage = NSImage(cgImage: image, size: pointSize)
        return pasteboard.writeObjects([nsImage])
    }

    /// Writes temporary PNG or HEIC image data without touching the pasteboard. When HEIC is selected with
    /// `hdrHEIC` true, encodes via the ISO gain-map HDR HEIC encoder so extension and bytes always match.
    func writeTemporaryImageAsync(
        _ image: CGImage,
        format: ImageExportFormat,
        hdrHEIC: Bool? = nil
    ) async -> URL? {
        guard format == .png || format == .heic,
              image.width > 0, image.height > 0, !Task.isCancelled
        else { return nil }
        let directoryURL = tempFileStore.directoryURL
        let maxRetained = tempFileStore.maxRetainedFiles
        let useHDRHEIC = hdrHEIC ?? (format == .heic)
        let writerTask = Task.detached(priority: .userInitiated) {
            TempScreenshotFileStore.writeTemporary(
                image,
                format: format,
                hdrHEIC: useHDRHEIC,
                directoryURL: directoryURL,
                maxRetainedFiles: maxRetained
            )
        }
        let url = await withTaskCancellationHandler {
            await writerTask.value
        } onCancel: {
            writerTask.cancel()
        }
        if Task.isCancelled, let url {
            tempFileStore.removeTemporaryFile(at: url)
            return nil
        }
        return url
    }

    func writeTemporaryPNGAsync(_ image: CGImage) async -> URL? {
        await writeTemporaryImageAsync(image, format: .png, hdrHEIC: false)
    }

    /// Writes the file URL only if the pasteboard has not changed since background encoding began, so late results do
    /// not overwrite newer content.
    @discardableResult
    func writeImageFileURLIfUnchanged(
        _ url: URL,
        expectedChangeCount: Int
    ) -> PasteboardFileWriteResult {
        if let fileURLWriteOverride {
            return fileURLWriteOverride(url, expectedChangeCount)
        }
        guard changeCount == expectedChangeCount else { return .superseded }
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL]) ? .written : .failed
    }

    /// Writes plain text (color-picker HEX, OCR results, text card copy).
    @discardableResult
    func writeString(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    /// Writes plain text only if the pasteboard has not changed since the background operation began, so late
    /// results do not overwrite newer user clipboard content.
    @discardableResult
    func writeStringIfUnchanged(
        _ text: String,
        expectedChangeCount: Int
    ) -> PasteboardFileWriteResult {
        guard !text.isEmpty else { return .failed }
        guard changeCount == expectedChangeCount else { return .superseded }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string) ? .written : .failed
    }

    /// Reads pasteboard content by priority: image -> valid color hex text -> safe rich text -> plain text -> nil.
    /// Requests image representations on demand in order (avoiding misreading Finder file:// icon TIFFs); for text,
    /// checks raw byte count before decoding the string.
    func readPinPayload() async -> PasteboardPinPayload? {
        lastReadErrorMessage = nil
        let imageResult = await readFirstValidImage()
        if let image = imageResult.image { return .image(image) }
        if Task.isCancelled { return nil }
        if let fileFailure = imageResult.blockedByFileURLMessage {
            lastReadErrorMessage = fileFailure
            return nil
        }

        if let textData = pasteboard.data(forType: .string) {
            guard textData.count <= Self.maxTextByteCount else {
                lastReadErrorMessage = L10n.format("pasteboard.textTooLongPin", Self.maxTextByteCount / 1024)
                return nil
            }
            guard let string = String(data: textData, encoding: .utf8) else {
                lastReadErrorMessage = L10n.tr("pasteboard.error.textEncodingPin")
                return nil
            }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let parsed = ColorConversion.parseHex(trimmed) {
                    return .color(hex: parsed.hex, color: parsed.color)
                }
                if let richText = readRichTextPayloadIfPresent() {
                    return .richText(richText)
                }
                return .text(string)
            }
        }
        if let richText = readRichTextPayloadIfPresent() {
            return .richText(richText)
        }
        lastReadErrorMessage = imageResult.failureMessage
        return nil
    }

    /// Supports "copy screenshot as file object" mode: only reads non-symlink PNG files inside this app's sandbox
    /// temporary directory.
    func readOwnTempPNGFileData(_ candidate: URL) -> Data? {
        let tempDir = tempFileStore.directoryURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedFile = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedFile.deletingLastPathComponent().path == tempDir.path,
              resolvedFile.pathExtension.lowercased() == "png",
              let values = try? candidate.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey]),
              values.isSymbolicLink != true,
              let fileSize = values.fileSize,
              fileSize > 0, fileSize <= Self.maxImageDataByteCount
        else {
            return nil
        }
        return try? Data(contentsOf: resolvedFile, options: .mappedIfSafe)
    }

    func decodeImageRepresentation(
        _ data: Data,
        isPNG: Bool
    ) async -> (image: CGImage?, failureMessage: String?) {
        do {
            let image = try await Task.detached(priority: .userInitiated) {
                try Self.decodeImage(
                    pngData: isPNG ? data : nil,
                    tiffData: isPNG ? nil : data
                )
            }.value
            return (image, nil)
        } catch PasteboardImageReadError.tooLarge {
            return (nil, L10n.tr("pasteboard.error.imageTooLarge"))
        } catch {
            return (nil, L10n.tr("pasteboard.error.imageDecodeFailed"))
        }
    }

    nonisolated static func decodeImage(
        pngData: Data?,
        tiffData: Data?,
        maxPixelCount: Int = maxImagePixelCount,
        maxDimension: Int = maxImageDimension
    ) throws -> CGImage {
        for data in [pngData, tiffData].compactMap(\.self) where !data.isEmpty {
            do {
                return try decodeSingleImageData(
                    data,
                    maxPixelCount: maxPixelCount,
                    maxDimension: maxDimension
                )
            } catch PasteboardImageReadError.undecodable {
                continue
            }
        }
        throw PasteboardImageReadError.undecodable
    }

    private nonisolated static func decodeSingleImageData(
        _ data: Data,
        maxPixelCount: Int,
        maxDimension: Int
    ) throws -> CGImage {
        guard data.count <= maxImageDataByteCount else { throw PasteboardImageReadError.tooLarge }
        guard let source = CGImageSourceCreateWithData(
                  data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              ), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber
        else {
            throw PasteboardImageReadError.undecodable
        }
        let pixelWidth = width.intValue
        let pixelHeight = height.intValue
        guard pixelWidth > 0, pixelHeight > 0 else {
            throw PasteboardImageReadError.undecodable
        }
        guard pixelWidth <= maxDimension, pixelHeight <= maxDimension,
              pixelWidth <= maxPixelCount / pixelHeight
        else {
            throw PasteboardImageReadError.tooLarge
        }
        guard let image = CGImageSourceCreateImageAtIndex(
            source,
            0,
            [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        ) else {
            throw PasteboardImageReadError.undecodable
        }
        return image
    }
}
