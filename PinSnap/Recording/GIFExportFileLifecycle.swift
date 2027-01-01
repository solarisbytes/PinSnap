import Foundation

enum GIFExportFileLifecycle {
    static let stagingPrefix = "export-"
    static let partialSuffix = ".partial.gif"

    @discardableResult
    static func makeStagingDirectory(
        _ directoryURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        try StagingFileSupport.makeStagingDirectory(directoryURL, fileManager: fileManager)
    }

    static func makeStagingURL(in directoryURL: URL) -> URL {
        directoryURL.appendingPathComponent(
            "\(stagingPrefix)\(UUID().uuidString)\(partialSuffix)",
            isDirectory: false
        )
    }

    @discardableResult
    static func cleanOrphanPartials(
        in directoryURL: URL,
        fileManager: FileManager = .default
    ) -> Int {
        StagingFileSupport.cleanOrphanFiles(
            in: directoryURL,
            prefix: stagingPrefix,
            suffix: partialSuffix,
            fileManager: fileManager
        )
    }

    struct CommitOperations: Sendable {
        var atomicDataWrite: @Sendable (Data, URL) throws -> Void

        static func live() -> CommitOperations {
            CommitOperations(atomicDataWrite: {
                try $0.write(to: $1, options: [.atomic])
            })
        }
    }

    /// Writes only to the explicitly authorized target URL using Foundation's atomic replace; no sibling files
    /// are left behind in user directories, and an old target survives pre-commit encoding/cancellation failures.
    static func commit(
        from stagingURL: URL,
        to destinationURL: URL,
        operations: CommitOperations = .live()
    ) throws {
        guard !refersToSameFile(stagingURL, destinationURL) else {
            throw GIFExportError.invalidDestination
        }
        guard FileManager.default.fileExists(atPath: stagingURL.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try Task.checkCancellation()
        let data = try Data(contentsOf: stagingURL, options: .mappedIfSafe)
        try Task.checkCancellation()
        try operations.atomicDataWrite(data, destinationURL)
    }

    static func refersToSameFile(_ first: URL, _ second: URL) -> Bool {
        if first.standardizedFileURL == second.standardizedFileURL { return true }
        let resolvedFirst = first.resolvingSymlinksInPath().standardizedFileURL
        let resolvedSecond = second.resolvingSymlinksInPath().standardizedFileURL
        if resolvedFirst == resolvedSecond { return true }
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey, .volumeIdentifierKey]
        guard let firstValues = try? resolvedFirst.resourceValues(forKeys: keys),
              let secondValues = try? resolvedSecond.resourceValues(forKeys: keys),
              let firstID = firstValues.fileResourceIdentifier,
              let secondID = secondValues.fileResourceIdentifier,
              let firstVolume = firstValues.volumeIdentifier,
              let secondVolume = secondValues.volumeIdentifier
        else { return false }
        return firstID.isEqual(secondID) && firstVolume.isEqual(secondVolume)
    }
}
