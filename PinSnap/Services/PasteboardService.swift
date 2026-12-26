import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Optional temporary PNG file storage for the pasteboard, used only when the user explicitly enables "copy as file
/// object".
final class TempScreenshotFileStore {
    let directoryURL: URL
    let maxRetainedFiles: Int
    private let fileManager: FileManager

    init(
        directoryURL: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapClipboard", isDirectory: true),
        maxRetainedFiles: Int = 5,
        fileManager: FileManager = .default
    ) {
        self.directoryURL = directoryURL
        self.maxRetainedFiles = max(1, maxRetainedFiles)
        self.fileManager = fileManager
    }

    func writeTemporaryPNG(_ image: CGImage) -> URL? {
        Self.writeTemporaryPNG(
            image,
            directoryURL: directoryURL,
            maxRetainedFiles: maxRetainedFiles,
            fileManager: fileManager
        )
    }

    static func writeTemporaryPNG(
        _ image: CGImage,
        directoryURL: URL,
        maxRetainedFiles: Int,
        fileManager: FileManager = .default
    ) -> URL? {
        do {
            try ensureSafeDirectory(at: directoryURL, fileManager: fileManager)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let suffix = UUID().uuidString.prefix(8).lowercased()
            let filename = "PinSnap-\(formatter.string(from: Date()))-\(suffix).png"
            let url = directoryURL.appendingPathComponent(filename)
            guard let data = CFDataCreateMutable(nil, 0),
                  let destination = CGImageDestinationCreateWithData(
                      data,
                      UTType.png.identifier as CFString,
                      1,
                      nil
                  )
            else {
                return nil
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                return nil
            }
            try (data as Data).write(to: url, options: .atomic)
            pruneOldFiles(
                in: directoryURL,
                maxRetainedFiles: maxRetainedFiles,
                protecting: url,
                fileManager: fileManager
            )
            return url
        } catch {
            return nil
        }
    }

    private static func ensureSafeDirectory(at directoryURL: URL, fileManager: FileManager) throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory) {
            let values = try directoryURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isSymbolicLink != true, values.isDirectory == true else {
                throw CocoaError(.fileWriteNoPermission)
            }
        } else {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    /// Deletes only PNG files inside this temporary directory for rollback of canceled/failed file copies, avoiding
    /// leftovers or deleting unrelated paths.
    func removeTemporaryPNG(at url: URL) {
        let standardizedDir = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        let standardizedFile = url.resolvingSymlinksInPath().standardizedFileURL
        guard standardizedFile.deletingLastPathComponent().path == standardizedDir.path,
              standardizedFile.pathExtension.lowercased() == "png"
        else { return }
        try? fileManager.removeItem(at: standardizedFile)
    }

    func pruneOldFiles(protecting protectedURL: URL? = nil) {
        Self.pruneOldFiles(
            in: directoryURL,
            maxRetainedFiles: maxRetainedFiles,
            protecting: protectedURL,
            fileManager: fileManager
        )
    }

    private static func pruneOldFiles(
        in directoryURL: URL,
        maxRetainedFiles: Int,
        protecting protectedURL: URL?,
        fileManager: FileManager
    ) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let sorted = urls.sorted { lhs, rhs in
            if let protectedURL {
                if lhs.standardizedFileURL == protectedURL.standardizedFileURL { return true }
                if rhs.standardizedFileURL == protectedURL.standardizedFileURL { return false }
            }
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            if lDate != rDate { return lDate > rDate }
            return lhs.lastPathComponent > rhs.lastPathComponent
        }
        guard sorted.count > maxRetainedFiles else { return }
        for stale in sorted.dropFirst(maxRetainedFiles) {
            try? fileManager.removeItem(at: stale)
        }
    }

    func cleanupAll() {
        guard fileManager.fileExists(atPath: directoryURL.path) else { return }
        try? fileManager.removeItem(at: directoryURL)
    }
}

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

    /// Asynchronously encodes a PNG to the temporary directory and returns a file URL; never touches the pasteboard so
    /// canceled results can be discarded safely.
    func writeTemporaryPNGAsync(_ image: CGImage) async -> URL? {
        guard image.width > 0, image.height > 0, !Task.isCancelled else { return nil }
        let directoryURL = tempFileStore.directoryURL
        let maxRetained = tempFileStore.maxRetainedFiles
        let writerTask = Task.detached(priority: .userInitiated) {
            TempScreenshotFileStore.writeTemporaryPNG(
                image,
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
            tempFileStore.removeTemporaryPNG(at: url)
            return nil
        }
        return url
    }

    /// Writes the file URL only if the pasteboard has not changed since background encoding began, so late results do
    /// not overwrite newer content.
    @discardableResult
    func writeImageFileURLIfUnchanged(
        _ url: URL,
        expectedChangeCount: Int
    ) -> PasteboardFileWriteResult {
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
