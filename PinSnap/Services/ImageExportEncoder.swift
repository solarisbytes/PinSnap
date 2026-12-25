import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageExportEncoderError: LocalizedError {
    case unsupportedFormat(ImageExportFormat)
    case destinationCreationFailed
    case finalizationFailed
    case opaqueFlattenFailed

    var errorDescription: String? {
        switch self {
        case let .unsupportedFormat(format): L10n.format("save.error.unsupportedFormat", format.displayTitle)
        case .destinationCreationFailed: L10n.tr("save.error.destinationCreateFailed")
        case .finalizationFailed: L10n.tr("save.error.finalizeFailed")
        case .opaqueFlattenFailed: L10n.tr("save.error.flattenFailed")
        }
    }
}

/// Stateless multi-format image encoding and safe atomic disk-write utilities.
enum ImageExportEncoder {
    nonisolated static func encode(
        _ image: CGImage,
        format: ImageExportFormat,
        quality: Double = 0.9
    ) throws -> Data {
        guard ImageExportFormat.isSupported(format) else {
            throw ImageExportEncoderError.unsupportedFormat(format)
        }
        let prepared = try prepareImage(image, for: format)
        guard let data = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(
                  data,
                  format.utType.identifier as CFString,
                  1,
                  nil
              )
        else {
            throw ImageExportEncoderError.destinationCreationFailed
        }
        let properties = destinationProperties(for: format, quality: quality)
        CGImageDestinationAddImage(destination, prepared, properties)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageExportEncoderError.finalizationFailed
        }
        return data as Data
    }

    nonisolated static func writeImage(
        _ image: CGImage,
        to url: URL,
        format: ImageExportFormat = .png,
        quality: Double = 0.9,
        beforeCommit: (() throws -> Void)? = nil
    ) throws {
        try Task.checkCancellation()
        guard ImageExportFormat.isSupported(format) else {
            throw ImageExportEncoderError.unsupportedFormat(format)
        }
        let prepared = try prepareImage(image, for: format)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnap-Save-\(UUID().uuidString).\(format.fileExtension)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard let destination = CGImageDestinationCreateWithURL(
            tempURL as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageExportEncoderError.destinationCreationFailed
        }
        let properties = destinationProperties(for: format, quality: quality)
        CGImageDestinationAddImage(destination, prepared, properties)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageExportEncoderError.finalizationFailed
        }

        try Task.checkCancellation()
        try beforeCommit?()
        try Task.checkCancellation()
        try commitTemporaryFile(at: tempURL, to: url)
    }

    private nonisolated static func prepareImage(_ image: CGImage, for format: ImageExportFormat) throws -> CGImage {
        guard format == .jpeg else { return image }
        let colorSpace: CGColorSpace = if let space = image.colorSpace, space.model == .rgb {
            space
        } else {
            CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImageExportEncoderError.opaqueFlattenFailed
        }
        let fullRect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(fullRect)
        context.draw(image, in: fullRect)
        guard let flattened = context.makeImage() else {
            throw ImageExportEncoderError.opaqueFlattenFailed
        }
        return flattened
    }

    private nonisolated static func destinationProperties(
        for format: ImageExportFormat,
        quality: Double
    ) -> CFDictionary? {
        guard format.supportsQuality else { return nil }
        let clamped = SavePreferences.clampedQuality(quality)
        return [kCGImageDestinationLossyCompressionQuality: clamped] as CFDictionary
    }

    private nonisolated static func commitTemporaryFile(at tempURL: URL, to destinationURL: URL) throws {
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: destinationURL.path) {
                _ = try fileManager.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: destinationURL)
            }
        } catch {
            // When Powerbox single-file authorization or cross-volume moves do not support direct rename, use atomic
            // writes to avoid leaving a partial file on failure.
            let encodedData = try Data(contentsOf: tempURL, options: .mappedIfSafe)
            try encodedData.write(to: destinationURL, options: [.atomic])
        }
    }
}
