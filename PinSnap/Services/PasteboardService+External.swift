import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ImageReadAttempt {
    var image: CGImage?
    var failureMessage: String?
    var blockedByFileURLMessage: String?
}

@MainActor
enum FileDropSupport {
    static func fileURLs(from draggingInfo: NSDraggingInfo) -> [URL] {
        (draggingInfo.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }
}

extension PasteboardService {
    nonisolated static let maxExternalDropFiles = 5

    func readFirstValidImage() async -> ImageReadAttempt {
        var lastFailure: String?
        let fileURLs = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        let declaredFileURL = pasteboard.types?.contains(where: {
            $0.rawValue == UTType.fileURL.identifier || $0.rawValue == "com.apple.pasteboard.promised-file-urls"
        }) ?? false
        let hasFileURL = !fileURLs.isEmpty || declaredFileURL

        if let pngData = pasteboard.data(forType: .png) {
            let result = await decodeImageRepresentation(pngData, isPNG: true)
            if Task.isCancelled { return ImageReadAttempt() }
            if let image = result.image { return ImageReadAttempt(image: image) }
            lastFailure = result.failureMessage
        }

        if Self.shouldSkipTIFFForFileURL(hasPNGData: false, hasFileURL: hasFileURL) {
            return await readImageFromFileURLs(fileURLs)
        }

        if let tiffData = pasteboard.data(forType: .tiff) {
            let result = await decodeImageRepresentation(tiffData, isPNG: false)
            if Task.isCancelled { return ImageReadAttempt() }
            if let image = result.image { return ImageReadAttempt(image: image) }
            lastFailure = result.failureMessage
        }
        return ImageReadAttempt(failureMessage: lastFailure)
    }

    private func readImageFromFileURLs(_ fileURLs: [URL]) async -> ImageReadAttempt {
        guard fileURLs.count == 1, let candidate = fileURLs.first else {
            let tip = L10n.tr("pasteboard.dropTip")
            return ImageReadAttempt(failureMessage: tip, blockedByFileURLMessage: tip)
        }
        if let fileData = readOwnTempPNGFileData(candidate) {
            let result = await decodeImageRepresentation(fileData, isPNG: true)
            if Task.isCancelled { return ImageReadAttempt() }
            if let image = result.image { return ImageReadAttempt(image: image) }
            return ImageReadAttempt(
                failureMessage: result.failureMessage,
                blockedByFileURLMessage: result.failureMessage
            )
        }
        let external = await Self.decodeExternalImageFile(at: candidate)
        if Task.isCancelled { return ImageReadAttempt() }
        if let image = external.image { return ImageReadAttempt(image: image) }
        let tip = L10n.tr("pasteboard.sandboxFileTip")
        return ImageReadAttempt(failureMessage: tip, blockedByFileURLMessage: tip)
    }

    /// Safely decodes external image files (PNG/JPG/JPEG/WebP/HEIC/TIFF/first frame of GIF), checking file attributes
    /// and metadata pixel limits before decoding.
    nonisolated static func decodeExternalImageFile(
        at url: URL,
        maxPixelCount: Int = maxImagePixelCount,
        maxDimension: Int = maxImageDimension,
        maxByteCount: Int = maxImageDataByteCount
    ) async -> (image: CGImage?, failureMessage: String?) {
        let task = Task.detached(priority: .userInitiated) {
            decodeExternalImageFileSync(
                at: url,
                maxPixelCount: maxPixelCount,
                maxDimension: maxDimension,
                maxByteCount: maxByteCount
            )
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private nonisolated static let allowedExternalImageUTIs: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.webP.identifier,
        UTType.heic.identifier, "public.heif", UTType.tiff.identifier, UTType.gif.identifier
    ]

    private nonisolated static func decodeExternalImageFileSync(
        at url: URL,
        maxPixelCount: Int,
        maxDimension: Int,
        maxByteCount: Int
    ) -> (image: CGImage?, failureMessage: String?) {
        guard !Task.isCancelled else { return (nil, nil) }
        let accessingScope = url.startAccessingSecurityScopedResource()
        defer {
            if accessingScope { url.stopAccessingSecurityScopedResource() }
        }
        if let error = externalFileValidationError(for: url, maxByteCount: maxByteCount) {
            return (nil, error)
        }
        guard !Task.isCancelled else { return (nil, nil) }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return (nil, L10n.tr("pasteboard.error.readFailed"))
        }
        do {
            let image = try decodeSingleExternalImage(
                data,
                maxPixelCount: maxPixelCount,
                maxDimension: maxDimension,
                maxByteCount: maxByteCount
            )
            return (image, nil)
        } catch PasteboardImageReadError.tooLarge {
            return (nil, L10n.tr("pasteboard.error.tooLarge"))
        } catch {
            return (nil, L10n.tr("pasteboard.error.unsupported"))
        }
    }

    private nonisolated static func externalFileValidationError(for url: URL, maxByteCount: Int) -> String? {
        guard url.isFileURL else { return L10n.tr("pasteboard.error.notLocalFile") }
        guard let values = try? url.resourceValues(
            forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        ) else {
            return L10n.tr("pasteboard.error.unreadable")
        }
        guard values.isSymbolicLink != true else { return L10n.tr("pasteboard.error.symlinkRejected") }
        guard values.isRegularFile == true else { return L10n.tr("pasteboard.error.notRegularFile") }
        guard let fileSize = values.fileSize, fileSize > 0, fileSize <= maxByteCount else {
            return L10n.tr("pasteboard.error.emptyOrOversized")
        }
        return nil
    }

    private nonisolated static func decodeSingleExternalImage(
        _ data: Data,
        maxPixelCount: Int,
        maxDimension: Int,
        maxByteCount: Int
    ) throws -> CGImage {
        guard data.count <= maxByteCount else { throw PasteboardImageReadError.tooLarge }
        guard let source = CGImageSourceCreateWithData(
                  data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              ), let sourceType = CGImageSourceGetType(source) as String?,
              allowedExternalImageUTIs.contains(sourceType),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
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

    /// Determines how to avoid misreading Finder's low-resolution icon TIFF when a `file://` URL is present.
    nonisolated static func shouldSkipTIFFForFileURL(
        hasPNGData: Bool,
        hasFileURL: Bool
    ) -> Bool {
        hasFileURL && !hasPNGData
    }

    func readRichTextPayloadIfPresent() -> PinRichTextPayload? {
        if let rtfData = pasteboard.data(forType: .rtf) {
            let parsed = RichTextSanitizer.parseSafeRTF(rtfData)
            if let parsed, parsed.hasFormatting { return parsed }
        }
        if let htmlData = pasteboard.data(forType: .html) {
            let parsed = RichTextSanitizer.parseSafeHTML(htmlData)
            if let parsed, parsed.hasFormatting { return parsed }
        }
        return nil
    }

    private func hasFileURLRepresentation() -> Bool {
        pasteboard.types?.contains {
            $0.rawValue == UTType.fileURL.identifier || $0.rawValue == "com.apple.pasteboard.promised-file-urls"
        } ?? false
    }

    func hasPlainTextOnPasteboard() -> Bool {
        guard let types = pasteboard.types, types.contains(.string) else { return false }
        return !hasFileURLRepresentation()
    }

    func readPlainTextForCodeCard(
        maxByteCount: Int = CodeCardFileLoader.maxSourceFileBytes
    ) -> (text: String?, errorMessage: String?) {
        guard !hasFileURLRepresentation(), let textData = pasteboard.data(forType: .string) else {
            return (nil, nil)
        }
        guard textData.count <= maxByteCount else {
            let limitKB = maxByteCount / 1024
            return (nil, L10n.format("pasteboard.textTooLongCodeCard", limitKB))
        }
        guard let string = String(data: textData, encoding: .utf8) else {
            return (nil, L10n.tr("pasteboard.error.textEncodingCodeCard"))
        }
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (nil, nil)
        }
        return (string, nil)
    }
}
