import Foundation

/// Shared staging directory creation and symlink-safe orphan partial cleanup.
enum StagingFileSupport {
    @discardableResult
    static func makeStagingDirectory(
        _ directoryURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
        return directoryURL
    }

    /// Removes only regular, non-symlink files directly inside `directoryURL` matching `prefix` and `suffix`.
    @discardableResult
    static func cleanOrphanFiles(
        in directoryURL: URL,
        prefix: String = "",
        suffix: String,
        fileManager: FileManager = .default
    ) -> Int {
        guard !suffix.isEmpty, let urls = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsSubdirectoryDescendants]
        ) else { return 0 }

        let parentPath = directoryURL.standardizedFileURL.path
        var removed = 0
        for url in urls {
            let name = url.lastPathComponent
            guard prefix.isEmpty || name.hasPrefix(prefix),
                  name.hasSuffix(suffix),
                  url.deletingLastPathComponent().standardizedFileURL.path == parentPath,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true
            else { continue }
            if (try? fileManager.removeItem(at: url)) != nil {
                removed += 1
            }
        }
        return removed
    }
}
