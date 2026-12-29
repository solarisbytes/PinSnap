import Foundation

enum RecordingFileLifecycle {
    static let partialExtensionSuffix = ".partial.mp4"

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

    /// Removes ONLY regular, non-symlink files ending in `.partial.mp4` directly inside `directoryURL`.
    /// Other extensions, user MP4s, subdirectories, and symlinks are never touched.
    @discardableResult
    static func cleanOrphanPartials(
        in directoryURL: URL,
        fileManager: FileManager = .default
    ) -> Int {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsSubdirectoryDescendants]
        ) else { return 0 }

        let ownedParent = directoryURL.standardizedFileURL.path
        var removed = 0
        for url in urls {
            guard url.lastPathComponent.hasSuffix(partialExtensionSuffix),
                  url.deletingLastPathComponent().standardizedFileURL.path == ownedParent,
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

    /// Collision-free `.mp4` URL in the target directory: `base.mp4`, then `base-1.mp4`, `base-2.mp4`, ...
    /// Existing files are never selected or overwritten.
    static func uniqueMP4URL(
        in directoryURL: URL,
        template: String,
        date: Date = Date(),
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL? {
        let base = SaveFileNameTemplate.renderBaseName(template: template, date: date)
        for attempt in 0 ..< SaveFileNameTemplate.maxCounterAttempts {
            let name = attempt == 0 ? "\(base).mp4" : "\(base)-\(attempt).mp4"
            let candidate = directoryURL.appendingPathComponent(name, isDirectory: false).standardizedFileURL
            guard candidate.deletingLastPathComponent().path == directoryURL.standardizedFileURL.path else {
                continue
            }
            if !fileExists(candidate) { return candidate }
        }
        return nil
    }

    static func defaultFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "PinSnap \(formatter.string(from: date)).mp4"
    }

    /// Moves finalized staging to `destination`. Bookmark saves pass `replacingExisting = false` so an existing user
    /// file is never overwritten (cross-volume copyItem also fails rather than clobbering). Save-panel URLs pass
    /// `replacingExisting = true` only after explicit user confirmation in NSSavePanel.
    struct MoveOperations: Sendable {
        var fileExists: @Sendable (URL) -> Bool
        var moveItem: @Sendable (URL, URL) throws -> Void
        var copyItem: @Sendable (URL, URL) throws -> Void
        var replaceItem: @Sendable (URL, URL) throws -> Void
        var removeItem: @Sendable (URL) throws -> Void
    }

    static func liveMoveOperations() -> MoveOperations {
        MoveOperations(
            fileExists: { FileManager.default.fileExists(atPath: $0.path) },
            moveItem: { try FileManager.default.moveItem(at: $0, to: $1) },
            copyItem: { try FileManager.default.copyItem(at: $0, to: $1) },
            replaceItem: { destination, sibling in
                _ = try FileManager.default.replaceItemAt(
                    destination,
                    withItemAt: sibling,
                    backupItemName: nil,
                    options: []
                )
            },
            removeItem: { try FileManager.default.removeItem(at: $0) }
        )
    }

    static func moveStagedFile(
        from sourceURL: URL,
        to destinationURL: URL,
        replacingExisting: Bool,
        operations: MoveOperations = liveMoveOperations()
    ) throws {
        guard operations.fileExists(sourceURL) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let destinationExists = operations.fileExists(destinationURL)
        if !replacingExisting, destinationExists {
            throw CocoaError(.fileWriteFileExists)
        }
        if !destinationExists, (try? operations.moveItem(sourceURL, destinationURL)) != nil {
            return
        }
        if !replacingExisting, operations.fileExists(destinationURL) {
            throw CocoaError(.fileWriteFileExists)
        }

        let siblingURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).partial.mp4")
        do {
            try operations.copyItem(sourceURL, siblingURL)
            let sourceSize = fileSize(sourceURL)
            let siblingSize = fileSize(siblingURL)
            if let sourceSize, let siblingSize, sourceSize != siblingSize {
                throw CocoaError(.fileWriteUnknown)
            }
            guard operations.fileExists(siblingURL) else { throw CocoaError(.fileNoSuchFile) }
            if operations.fileExists(destinationURL) {
                try operations.replaceItem(destinationURL, siblingURL)
            } else {
                try operations.moveItem(siblingURL, destinationURL)
            }
        } catch {
            try? operations.removeItem(siblingURL)
            throw error
        }
        if operations.fileExists(sourceURL) {
            try? operations.removeItem(sourceURL)
        }
    }

    private static func fileSize(_ url: URL) -> Int64? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
    }
}
