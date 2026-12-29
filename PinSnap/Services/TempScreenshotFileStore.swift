import CoreGraphics
import Foundation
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
        writeTemporary(image, format: .png)
    }

    func writeTemporary(_ image: CGImage, format: ImageExportFormat, hdrHEIC: Bool? = nil) -> URL? {
        Self.writeTemporary(
            image,
            format: format,
            hdrHEIC: hdrHEIC,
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
        writeTemporary(
            image,
            format: .png,
            hdrHEIC: false,
            directoryURL: directoryURL,
            maxRetainedFiles: maxRetainedFiles,
            fileManager: fileManager
        )
    }

    static func writeTemporary(
        _ image: CGImage,
        format: ImageExportFormat,
        hdrHEIC: Bool? = nil,
        directoryURL: URL,
        maxRetainedFiles: Int,
        fileManager: FileManager = .default
    ) -> URL? {
        guard format == .png || format == .heic else { return nil }
        do {
            try ensureSafeDirectory(at: directoryURL, fileManager: fileManager)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let suffix = UUID().uuidString.prefix(8).lowercased()
            let filename = "PinSnap-\(formatter.string(from: Date()))-\(suffix).\(format.fileExtension)"
            let url = directoryURL.appendingPathComponent(filename)
            let data: Data = if format == .heic, hdrHEIC ?? true {
                try ImageExportEncoder.encodeHDRHEIC(image)
            } else {
                try ImageExportEncoder.encode(image, format: format)
            }
            try data.write(to: url, options: .atomic)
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
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
        } else {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    /// Deletes only PinSnap-generated regular non-symlink PNG/HEIC files directly inside the canonical temp
    /// directory. Never follows symlinks or removes arbitrary/unrelated files.
    func removeTemporaryFile(at url: URL) {
        guard Self.isOwnedTemporaryFile(url, in: directoryURL) else { return }
        try? fileManager.removeItem(at: url.resolvingSymlinksInPath().standardizedFileURL)
    }

    func removeTemporaryPNG(at url: URL) {
        removeTemporaryFile(at: url)
    }

    static func isOwnedTemporaryFile(
        _ url: URL,
        in directoryURL: URL
    ) -> Bool {
        let standardizedDir = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        let standardizedFile = url.resolvingSymlinksInPath().standardizedFileURL
        guard standardizedFile.deletingLastPathComponent().path == standardizedDir.path,
              standardizedFile.lastPathComponent.hasPrefix("PinSnap-")
        else { return false }
        let ext = standardizedFile.pathExtension.lowercased()
        guard ext == "png" || ext == "heic",
              let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
              values.isSymbolicLink != true,
              values.isRegularFile == true
        else { return false }
        let standardizedValues = try? standardizedFile.resourceValues(forKeys: [.isSymbolicLinkKey])
        return standardizedValues?.isSymbolicLink != true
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
        let owned = urls.filter {
            isOwnedTemporaryFile($0, in: directoryURL)
        }
        let sorted = owned.sorted { lhs, rhs in
            if let protectedURL {
                let leftProtected = lhs.standardizedFileURL == protectedURL.standardizedFileURL
                let rightProtected = rhs.standardizedFileURL == protectedURL.standardizedFileURL
                if leftProtected != rightProtected { return leftProtected }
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
