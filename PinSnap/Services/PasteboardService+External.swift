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
            let tip = "请将图片文件拖放到菜单栏图标或已有贴图上创建贴图"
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
        let tip = "沙盒限制无法直接读取剪贴板文件，请将图片文件拖放到菜单栏图标或已有贴图上"
        return ImageReadAttempt(failureMessage: tip, blockedByFileURLMessage: tip)
    }

    /// 安全解码外部图片文件（PNG/JPG/JPEG/WebP/HEIC/TIFF/GIF 首帧），先检查文件属性与元数据像素上限再解码。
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
            return (nil, "无法读取图片文件内容")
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
            return (nil, "图片尺寸过大，未创建贴图（已限制像素与数据大小）")
        } catch {
            return (nil, "图片格式不支持或已损坏，未创建贴图")
        }
    }

    private nonisolated static func externalFileValidationError(for url: URL, maxByteCount: Int) -> String? {
        guard url.isFileURL else { return "仅支持本地图片文件" }
        guard let values = try? url.resourceValues(
            forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        ) else {
            return "无法读取图片文件，请确认文件存在且已授权访问"
        }
        guard values.isSymbolicLink != true else { return "安全限制：已拒绝读取符号链接文件" }
        guard values.isRegularFile == true else { return "仅支持常规图片文件" }
        guard let fileSize = values.fileSize, fileSize > 0, fileSize <= maxByteCount else {
            return "图片文件为空或超过大小上限"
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

    /// 决定存在 `file://` URL 时如何避免误读访达低分辨率图标 TIFF。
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
            return (nil, "剪贴板文本超过 \(limitKB) KB 上限，已打开空白代码卡片")
        }
        guard let string = String(data: textData, encoding: .utf8) else {
            return (nil, "剪贴板文本编码无法识别，已打开空白代码卡片")
        }
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (nil, nil)
        }
        return (string, nil)
    }
}
