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
    case invalidAppBundle
    case signatureInvalid
    case targetInvalid
    case destinationNotWritable
    case replacementFailed
    case restoreFailed(backupPath: String)

    var errorDescription: String? {
        switch self {
        case .missingSHA256: "发布清单缺少有效的 SHA256 校验值，已取消自动安装"
        case .invalidDownloadURL: "更新包下载地址无效"
        case .invalidDownloadResponse: "下载服务器返回了无效响应"
        case let .badHTTPStatus(code): "下载更新包失败（HTTP \(code)）"
        case .packageTooLarge: "更新包体积超出安全限制"
        case .sha256Mismatch: "更新包 SHA256 校验不匹配，已取消安装，原应用未改动"
        case .invalidArchive: "更新包解压失败、解压超时或压缩包路径不合法"
        case .unsupportedArchive: "暂不支持包含加密、分卷或特殊结构的压缩包"
        case .archiveTooLarge: "解压后的文件体积或数量超出安全限制"
        case .invalidAppBundle: "更新包中的应用信息不匹配（Bundle ID 或版本不符）"
        case .signatureInvalid: "更新包中的应用代码签名校验未通过"
        case .targetInvalid: "当前应用位置不支持自动替换，请使用一键脚本或手动安装"
        case .destinationNotWritable: "没有应用所在目录的写入权限，请使用一键脚本或浏览器下载更新"
        case .replacementFailed: "原子替换未成功，原应用未被改动或移动。请稍后重试或使用一键脚本安装"
        case let .restoreFailed(backupPath):
            "无法自动恢复原版本。原版本完整保留在：\(backupPath)。请保留该目录并用一键安装脚本修复，或从该目录取回 PinSnap.app"
        }
    }
}

nonisolated struct StagedAppUpdate: Sendable, Equatable {
    let targetAppURL: URL
    let stageDirectoryURL: URL
    /// commit 前指向新版本；原子交换后指向被换下的旧版本。
    let stagedAppURL: URL
}

/// 下载、SHA256 校验、受限解压、签名校验与原子交换；调用方负责用户授权和退出重启时机。
nonisolated struct UpdateInstaller: Sendable {
    typealias DownloadHandler = @Sendable (URLRequest, URL) async throws -> (URL, URLResponse)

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
            self.downloadHandler = { request, destination in
                try await downloader.download(request: request, to: destination)
            }
        }
    }

    func downloadAndExtract(
        update: ValidatedReleaseUpdate,
        workDirectory: URL,
        onProgress: @escaping @MainActor (String) -> Void = { _ in }
    ) async throws -> URL {
        guard let sha256 = update.sha256,
              sha256.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil
        else { throw UpdateInstallError.missingSHA256 }
        guard update.downloadURL.scheme?.lowercased() == "https" else {
            throw UpdateInstallError.invalidDownloadURL
        }

        try Task.checkCancellation()
        try fileOperations.createDirectory(workDirectory, true)
        await onProgress("正在下载更新包…")
        var request = URLRequest(
            url: update.downloadURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        request.httpShouldHandleCookies = false
        let archiveURL = workDirectory.appendingPathComponent("PinSnap.zip")
        let (_, response) = try await downloadHandler(request, archiveURL)
        try Task.checkCancellation()
        try validateDownloadResponse(response)

        let byteCount = try fileByteCount(at: archiveURL)
        guard byteCount > 0, byteCount <= Self.maxPackageByteCount else {
            throw UpdateInstallError.packageTooLarge
        }

        await onProgress("正在校验 SHA256…")
        guard try sha256Hex(of: archiveURL) == sha256.lowercased() else {
            throw UpdateInstallError.sha256Mismatch
        }
        try Task.checkCancellation()

        await onProgress("正在解压并校验应用签名…")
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
            throw UpdateInstallError.invalidAppBundle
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

    /// 同目录同文件系统 RENAME_SWAP：失败时两个路径保持交换前状态，不出现目标缺失窗口。
    func commitPreparedReplacement(_ staged: StagedAppUpdate) throws {
        do {
            try fileOperations.swapItems(staged.targetAppURL, staged.stagedAppURL)
        } catch {
            try? fileOperations.removeItem(staged.stageDirectoryURL)
            throw UpdateInstallError.replacementFailed
        }
    }

    /// 将旧包与新包再次原子交换回来。交换失败时保留两个 App，绝不清理装有原版本的目录。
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

    /// 启动时尽力清理上次异常退出遗留的暂存目录；无权限时不提示、不影响当前运行。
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
