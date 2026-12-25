import Foundation
@testable import PinSnap
import Testing

@MainActor
struct UpdateAtomicSwapTests {
    @Test("原子交换失败时原 App 留在目标路径且清理暂存目录，不进入半替换状态")
    func failedCommitLeavesOriginalIntact() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var operations = UpdateFileOperations.live
        operations.swapItems = { _, _ in throw UpdateInstallError.replacementFailed }
        let installer = UpdateInstaller(fileOperations: operations)
        let staged = try installer.prepareReplacement(
            extractedAppURL: fixture.sourceApp,
            targetAppURL: fixture.targetApp,
            installationDirectory: fixture.installDirectory,
            expectedVersion: #require(AppVersion(parsing: "0.2.0"))
        )

        #expect(throws: UpdateInstallError.replacementFailed) {
            try installer.commitPreparedReplacement(staged)
        }
        #expect(try readMarker(fixture.targetApp) == "old-app")
        #expect(!FileManager.default.fileExists(atPath: staged.stageDirectoryURL.path))
    }

    @Test("回滚原子交换失败时绝不删除装有原版本的暂存目录，之后仍可恢复")
    func failedRollbackPreservesOriginalBundle() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let healthyInstaller = UpdateInstaller()
        let staged = try healthyInstaller.prepareReplacement(
            extractedAppURL: fixture.sourceApp,
            targetAppURL: fixture.targetApp,
            installationDirectory: fixture.installDirectory,
            expectedVersion: #require(AppVersion(parsing: "0.2.0"))
        )
        try healthyInstaller.commitPreparedReplacement(staged)
        #expect(try readMarker(fixture.targetApp) == "new-app")
        #expect(try readMarker(staged.stagedAppURL) == "old-app")

        var failingOperations = UpdateFileOperations.live
        failingOperations.swapItems = { _, _ in throw UpdateInstallError.replacementFailed }
        let failingInstaller = UpdateInstaller(fileOperations: failingOperations)
        #expect(throws: UpdateInstallError.restoreFailed(backupPath: staged.stagedAppURL.path)) {
            try failingInstaller.rollbackInstallation(staged)
        }
        #expect(try readMarker(fixture.targetApp) == "new-app")
        #expect(try readMarker(staged.stagedAppURL) == "old-app")
        #expect(FileManager.default.fileExists(atPath: staged.stageDirectoryURL.path))

        try healthyInstaller.rollbackInstallation(staged)
        #expect(try readMarker(fixture.targetApp) == "old-app")
        #expect(!FileManager.default.fileExists(atPath: staged.stageDirectoryURL.path))
    }

    @Test("目录写入探测失败返回明确权限错误且原 App 不动；错误文案含保留路径")
    func writeProbeFailureAndRestoreMessage() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var operations = UpdateFileOperations.live
        operations.createDirectory = { url, withIntermediates in
            if url.lastPathComponent.hasPrefix(".PinSnapProbe-") {
                throw UpdateInstallError.destinationNotWritable
            }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: withIntermediates)
        }
        let installer = UpdateInstaller(fileOperations: operations)
        #expect(throws: UpdateInstallError.destinationNotWritable) {
            _ = try installer.prepareReplacement(
                extractedAppURL: fixture.sourceApp,
                targetAppURL: fixture.targetApp,
                installationDirectory: fixture.installDirectory,
                expectedVersion: #require(AppVersion(parsing: "0.2.0"))
            )
        }
        #expect(try readMarker(fixture.targetApp) == "old-app")
        let message = UpdateInstallError.restoreFailed(backupPath: "/Applications/.PinSnapUpdate-kept").errorDescription
        #expect(message?.contains("/Applications/.PinSnapUpdate-kept") == true)
        #expect(message?.contains("完整保留") == true)
    }

    @Test("ZIP local header 文件名与中央目录不一致或实际文件总量超预算均拒绝")
    func localHeaderMismatchAndExtractedBudgetRejected() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let zipURL = fixture.root.appendingPathComponent("test.zip")
        #expect(runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", fixture.sourceApp.path, zipURL.path]) == 0)

        var bytes = try Data(contentsOf: zipURL)
        guard bytes.count > 40 else { throw UpdateInstallError.invalidArchive }
        // 第一个 local header 的文件名首字节改掉，中央目录保持不动。
        bytes[30] = bytes[30] == 0x50 ? 0x58 : 0x50
        let corruptedZip = fixture.root.appendingPathComponent("corrupted.zip")
        try bytes.write(to: corruptedZip)
        #expect(throws: UpdateInstallError.invalidArchive) {
            try UpdateZipValidator.validate(zipURL: corruptedZip, maxExtractedBytes: 100_000_000)
        }
        #expect(throws: UpdateInstallError.archiveTooLarge) {
            try UpdateBundleVerifier.validateExtractedByteBudget(in: fixture.sourceApp, maxBytes: 32)
        }
        try UpdateBundleVerifier.validateExtractedByteBudget(in: fixture.sourceApp, maxBytes: 100_000_000)
    }

    @Test("启动清理只删除非符号链接的遗留暂存目录，保留外部目录与普通目录")
    func staleStagingCleanupIsScopedAndSymlinkSafe() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("PinSnap.app", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let stale = root.appendingPathComponent(".PinSnapUpdate-stale", isDirectory: true)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: false)
        let unrelated = root.appendingPathComponent("KeepMe", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let external = root.appendingPathComponent("External", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: false)
        let symlink = root.appendingPathComponent(".PinSnapUpdate-link")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: external)

        let removed = UpdateInstaller().cleanupStaleStagingDirectories(
            in: root,
            targetAppURL: target
        )
        #expect(removed == 1)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: symlink.path))
        #expect(FileManager.default.fileExists(atPath: external.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }

    private struct Fixture {
        let root: URL
        let sourceApp: URL
        let installDirectory: URL
        let targetApp: URL
    }

    private func makeFixture() throws -> Fixture {
        let root = try makeTempDirectory()
        let sourceApp = root.appendingPathComponent("New/PinSnap.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: sourceApp.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
        let executable = sourceApp.appendingPathComponent("Contents/MacOS/PinSnap")
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let plist: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "PinSnap",
            "CFBundleIdentifier": "io.github.solarisbytes.PinSnap",
            "CFBundleShortVersionString": "0.2.0",
            "CFBundleVersion": "1"
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: sourceApp.appendingPathComponent("Contents/Info.plist"))
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data("new-app".utf8).write(to: sourceApp.appendingPathComponent("Contents/marker.txt"))
        #expect(runTool("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", sourceApp.path]) == 0)

        let installDirectory = root.appendingPathComponent("Applications", isDirectory: true)
        let targetApp = installDirectory.appendingPathComponent("PinSnap.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: targetApp.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("old-app".utf8).write(to: targetApp.appendingPathComponent("Contents/marker.txt"))
        return Fixture(root: root, sourceApp: sourceApp, installDirectory: installDirectory, targetApp: targetApp)
    }

    private func readMarker(_ app: URL) throws -> String {
        try String(data: Data(contentsOf: app.appendingPathComponent("Contents/marker.txt")), encoding: .utf8) ?? ""
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdateAtomicSwapTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func runTool(_ path: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}
