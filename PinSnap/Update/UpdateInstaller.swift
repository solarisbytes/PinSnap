import CryptoKit
import Foundation

nonisolated enum UpdateInstallError: LocalizedError, Equatable {
    case missingSHA256
    case invalidDownloadURL
    case invalidDownloadResponse
    case badHTTPStatus(Int)
    case packageTooLarge
    case sha256Mismatch
    case invalidArchive
    case unsupportedArchive
    case archiveTooLarge
    case appBundleStructureInvalid
    case appBundleIdentifierMismatch(expected: String, actual: String?)
    case appBundleVersionMismatch(expected: String, actual: String?)
    case appBundleExecutableInvalid
    case appBundleExecutableMissing(String)
    case appBundleExecutableNotExecutable(String)
    case appBundleUnsafeSymlink
    case invalidReleaseVersion(String)
    case signatureInvalid
    case targetInvalid
    case destinationNotWritable
    case replacementFailed
    case restoreFailed(backupPath: String)

    var errorDescription: String? {
        switch self {
        case .missingSHA256: L10n.tr("update.error.missingSHA256")
        case .invalidDownloadURL: L10n.tr("update.error.invalidDownloadURL")
        case .invalidDownloadResponse: L10n.tr("update.error.invalidDownloadResponse")
        case let .badHTTPStatus(code): L10n.format("update.error.badHTTPStatus", code)
        case .packageTooLarge: L10n.tr("update.error.packageTooLarge")
        case .sha256Mismatch: L10n.tr("update.error.sha256Mismatch")
        case .invalidArchive: L10n.tr("update.error.invalidArchive")
        case .unsupportedArchive: L10n.tr("update.error.unsupportedArchive")
        case .archiveTooLarge: L10n.tr("update.error.archiveTooLarge")
        case .appBundleStructureInvalid: L10n.tr("update.error.appBundleStructure")
        case let .appBundleIdentifierMismatch(expected, actual):
            L10n.format(
                "update.error.appBundleIdentifier",
                expected,
                actual ?? L10n.tr("update.error.missingValue")
            )
        case let .appBundleVersionMismatch(expected, actual):
            L10n.format(
                "update.error.appBundleVersion",
                expected,
                actual ?? L10n.tr("update.error.missingValue")
            )
        case .appBundleExecutableInvalid: L10n.tr("update.error.appBundleExecutableInvalid")
        case let .appBundleExecutableMissing(name):
            L10n.format("update.error.appBundleExecutableMissing", name)
        case let .appBundleExecutableNotExecutable(name):
            L10n.format("update.error.appBundleExecutableNotExecutable", name)
        case .appBundleUnsafeSymlink: L10n.tr("update.error.appBundleUnsafeSymlink")
        case let .invalidReleaseVersion(version):
            L10n.format("update.error.invalidReleaseVersion", version)
        case .signatureInvalid: L10n.tr("update.error.signatureInvalid")
        case .targetInvalid: L10n.tr("update.error.targetInvalid")
        case .destinationNotWritable: L10n.tr("update.error.destinationNotWritable")
        case .replacementFailed: L10n.tr("update.error.replacementFailed")
        case let .restoreFailed(backupPath):
            L10n.format("update.error.restoreFailed", backupPath)
        }
    }
}

nonisolated struct UpdateDownloadProgress: Sendable, Equatable {
    let downloadedBytes: Int64
    let totalBytes: Int64?

    var fractionCompleted: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(1, max(0, Double(downloadedBytes) / Double(totalBytes)))
    }

    var statusMessage: String {
        let downloaded = Self.formatBytes(downloadedBytes)
        guard let totalBytes, totalBytes > 0 else {
            return L10n.format("update.progress.downloadingWithoutTotal", downloaded)
        }
        return L10n.format(
            "update.progress.downloadingWithTotal",
            downloaded,
            Self.formatBytes(totalBytes)
        )
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

nonisolated enum UpdateInstallPhase: Sendable, Equatable {
    case downloading
    case verifying
    case extracting
}

nonisolated enum UpdateInstallProgress: Sendable, Equatable {
    case status(UpdateInstallPhase, String)
    case download(UpdateDownloadProgress)
}

nonisolated struct StagedAppUpdate: Sendable, Equatable {
    let targetAppURL: URL
    let stageDirectoryURL: URL
    /// Points to the new version before commit; after the atomic swap, points to the displaced old version.
    let stagedAppURL: URL
}

/// Downloads, SHA256 verification, bounded extraction, signature verification, and atomic swap; callers handle user
/// authorization and quit/relaunch timing.
nonisolated struct UpdateInstaller: Sendable {
    typealias DownloadHandler = @Sendable (
        URLRequest,
        URL,
        @escaping @Sendable (UpdateDownloadProgress) -> Void
    ) async throws -> (URL, URLResponse)

    static let maxPackageByteCount: Int64 = 524_288_000
    static let maxExtractedByteCount: UInt64 = 1_073_741_824

    private let downloadHandler: DownloadHandler
    private let expectedBundleID: String
    private let fileOperations: UpdateFileOperations

    init(
        expectedBundleID: String = "io.github.solarisbytes.PinSnap",
        fileOperations: UpdateFileOperations = .live,
        downloadHandler: DownloadHandler? = nil
    ) {
        self.expectedBundleID = expectedBundleID
        self.fileOperations = fileOperations
        if let downloadHandler {
            self.downloadHandler = downloadHandler
        } else {
            let downloader = BoundedPackageDownloader()
            self.downloadHandler = { request, destination, onProgress in
                try await downloader.download(request: request, to: destination, onProgress: onProgress)
            }
        }
    }

    func downloadAndExtract(
        update: ValidatedReleaseUpdate,
        workDirectory: URL,
        onProgress: @escaping @MainActor (UpdateInstallProgress) -> Void = { _ in }
    ) async throws -> URL {
        guard let sha256 = update.sha256,
              sha256.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil
        else { throw UpdateInstallError.missingSHA256 }
        guard update.downloadURL.scheme?.lowercased() == "https" else {
            throw UpdateInstallError.invalidDownloadURL
        }

        try Task.checkCancellation()
        try fileOperations.createDirectory(workDirectory, true)
        await onProgress(.status(.downloading, L10n.tr("update.progress.downloading")))
        var request = URLRequest(
            url: update.downloadURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        request.httpShouldHandleCookies = false
        let archiveURL = workDirectory.appendingPathComponent("PinSnap.zip")
        let (_, response) = try await downloadHandler(request, archiveURL) { progress in
            Task { @MainActor in
                onProgress(.download(progress))
            }
        }
        try Task.checkCancellation()
        try validateDownloadResponse(response)

        let byteCount = try fileByteCount(at: archiveURL)
        guard byteCount > 0, byteCount <= Self.maxPackageByteCount else {
            throw UpdateInstallError.packageTooLarge
        }

        await onProgress(.status(.verifying, L10n.tr("update.progress.verifying")))
        guard try sha256Hex(of: archiveURL) == sha256.lowercased() else {
            throw UpdateInstallError.sha256Mismatch
        }
        try Task.checkCancellation()

        await onProgress(.status(.extracting, L10n.tr("update.progress.extracting")))
        try UpdateZipValidator.validate(zipURL: archiveURL, maxExtractedBytes: Self.maxExtractedByteCount)
        let extractDirectory = workDirectory.appendingPathComponent("Unpack", isDirectory: true)
        try fileOperations.createDirectory(extractDirectory, true)
        let status = try await runExtractTool(archiveURL: archiveURL, extractDirectory: extractDirectory)
        try Task.checkCancellation()
        guard status == 0 else { throw UpdateInstallError.invalidArchive }

        let extractedApp = extractDirectory.appendingPathComponent("PinSnap.app", isDirectory: true)
        try verifyExtractedApp(at: extractedApp, update: update)
        try Task.checkCancellation()
        return extractedApp
    }

    private func verifyExtractedApp(at appURL: URL, update: ValidatedReleaseUpdate) throws {
        guard let expectedVersion = AppVersion(parsing: update.displayVersion) else {
            throw UpdateInstallError.invalidReleaseVersion(update.displayVersion)
        }
        try UpdateBundleVerifier.verify(
            at: appURL,
            expectedBundleID: expectedBundleID,
            expectedVersion: expectedVersion
        )
        try UpdateBundleVerifier.validateExtractedByteBudget(
            in: appURL,
            maxBytes: Self.maxExtractedByteCount
        )
        try UpdateBundleVerifier.rejectEscapingSymlinks(in: appURL)
    }

    func prepareReplacement(
        extractedAppURL: URL,
        targetAppURL: URL,
        installationDirectory: URL,
        expectedVersion: AppVersion
    ) throws -> StagedAppUpdate {
        guard targetAppURL.lastPathComponent == "PinSnap.app",
              targetAppURL.standardizedFileURL.deletingLastPathComponent().path
              == installationDirectory.standardizedFileURL.path,
              UpdateBundleVerifier.isRealDirectory(targetAppURL), try !isSymbolicLink(targetAppURL),
              !targetAppURL.path.contains("/AppTranslocation/")
        else { throw UpdateInstallError.targetInvalid }
        try probeWriteAccess(in: installationDirectory)

        let stageDirectory = installationDirectory
            .appendingPathComponent(".PinSnapUpdate-\(UUID().uuidString)", isDirectory: true)
        let stagedApp = stageDirectory.appendingPathComponent("PinSnap.app", isDirectory: true)
        do {
            try fileOperations.createDirectory(stageDirectory, false)
            try fileOperations.copyItem(extractedAppURL, stagedApp)
            try UpdateBundleVerifier.verify(
                at: stagedApp,
                expectedBundleID: expectedBundleID,
                expectedVersion: expectedVersion
            )
            try UpdateBundleVerifier.rejectEscapingSymlinks(in: stagedApp)
        } catch {
            try? fileOperations.removeItem(stageDirectory)
            throw error
        }

        return StagedAppUpdate(
            targetAppURL: targetAppURL,
            stageDirectoryURL: stageDirectory,
            stagedAppURL: stagedApp
        )
    }

    /// Same-directory, same-filesystem RENAME_SWAP: on failure both paths remain as before the swap, with no window
    /// where the target is missing.
    func commitPreparedReplacement(_ staged: StagedAppUpdate) throws {
        do {
            try fileOperations.swapItems(staged.targetAppURL, staged.stagedAppURL)
        } catch {
            try? fileOperations.removeItem(staged.stageDirectoryURL)
            throw UpdateInstallError.replacementFailed
        }
    }

    /// Atomically swaps old and new bundles back. On swap failure both apps are preserved and the directory holding the
    /// original version is never cleaned up.
    func rollbackInstallation(_ staged: StagedAppUpdate) throws {
        do {
            try fileOperations.swapItems(staged.targetAppURL, staged.stagedAppURL)
        } catch {
            throw UpdateInstallError.restoreFailed(backupPath: staged.stagedAppURL.path)
        }
        finishInstallation(staged)
    }

    func finishInstallation(_ staged: StagedAppUpdate) {
        let stageParent = staged.stageDirectoryURL.standardizedFileURL.deletingLastPathComponent().path
        let targetParent = staged.targetAppURL.standardizedFileURL.deletingLastPathComponent().path
        guard stageParent == targetParent,
              staged.stageDirectoryURL.lastPathComponent.hasPrefix(".PinSnapUpdate-"),
              (try? isSymbolicLink(staged.stageDirectoryURL)) != true
        else { return }
        try? fileOperations.removeItem(staged.stageDirectoryURL)
    }

    /// Best-effort cleanup of staging directories left by a previous abnormal exit at launch; stays silent and does not
    /// affect the current run when permission is missing.
    @discardableResult
    func cleanupStaleStagingDirectories(in installationDirectory: URL, targetAppURL: URL) -> Int {
        let fileManager = FileManager.default
        guard isRealDirectoryWithoutSymlink(targetAppURL),
              let entries = try? fileManager.contentsOfDirectory(
                  at: installationDirectory,
                  includingPropertiesForKeys: nil
              )
        else { return 0 }
        var removed = 0
        for entry in entries where entry.lastPathComponent.hasPrefix(".PinSnapUpdate-") {
            guard (try? isSymbolicLink(entry)) != true else { continue }
            do {
                try fileOperations.removeItem(entry)
                removed += 1
            } catch {
                continue
            }
        }
        return removed
    }

    private func validateDownloadResponse(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse,
              response.url?.scheme?.lowercased() == "https"
        else { throw UpdateInstallError.invalidDownloadResponse }
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw UpdateInstallError.badHTTPStatus(httpResponse.statusCode)
        }
        if httpResponse.expectedContentLength > Self.maxPackageByteCount {
            throw UpdateInstallError.packageTooLarge
        }
    }

    private func runExtractTool(archiveURL: URL, extractDirectory: URL) async throws -> Int32 {
        do {
            return try await UpdateToolRunner.run(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", archiveURL.path, extractDirectory.path],
                timeout: 120
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw UpdateInstallError.invalidArchive
        }
    }

    private func fileByteCount(at url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? -1
    }

    private func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func probeWriteAccess(in directory: URL) throws {
        guard UpdateBundleVerifier.isRealDirectory(directory) else {
            throw UpdateInstallError.destinationNotWritable
        }
        let probe = directory.appendingPathComponent(".PinSnapProbe-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileOperations.createDirectory(probe, false)
            try fileOperations.removeItem(probe)
        } catch {
            try? fileOperations.removeItem(probe)
            throw UpdateInstallError.destinationNotWritable
        }
    }

    private func isRealDirectoryWithoutSymlink(_ url: URL) -> Bool {
        UpdateBundleVerifier.isRealDirectory(url) && ((try? isSymbolicLink(url)) == false)
    }

    private func isSymbolicLink(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink ?? false
    }
}
