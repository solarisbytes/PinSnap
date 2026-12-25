import CryptoKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct UpdateInstallerTests {
    private let bundleID = "io.github.solarisbytes.PinSnap"

    @Test(
        "Download verifies SHA256, extracts, checks signature/version, then replaces, rolls back, cleans backups"
    )
    func downloadVerifyReplaceAndRollback() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceApp = try makeSignedApp(in: root, version: "0.2.0", marker: "new-version")
        let zipURL = try makeZip(from: sourceApp, in: root)
        let sha256 = try sha256Hex(Data(contentsOf: zipURL))
        let update = try makeUpdate(sha256: sha256)

        let extractedApp = try await makeInstaller(zipURL: zipURL).downloadAndExtract(
            update: update,
            workDirectory: root.appendingPathComponent("Work", isDirectory: true)
        )
        #expect(FileManager.default.fileExists(atPath: extractedApp.appendingPathComponent("Contents/Info.plist").path))

        let installDirectory = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: installDirectory, withIntermediateDirectories: true)
        let targetApp = installDirectory.appendingPathComponent("PinSnap.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: targetApp.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("old-version".utf8).write(to: markerURL(in: targetApp))

        let installer = UpdateInstaller()
        let version = try #require(AppVersion(parsing: "0.2.0"))
        let firstStage = try installer.prepareReplacement(
            extractedAppURL: extractedApp,
            targetAppURL: targetApp,
            installationDirectory: installDirectory,
            expectedVersion: version
        )
        #expect(try readMarker(in: targetApp) == "old-version")
        try installer.commitPreparedReplacement(firstStage)
        #expect(try readMarker(in: targetApp) == "new-version")

        try installer.rollbackInstallation(firstStage)
        #expect(try readMarker(in: targetApp) == "old-version")
        #expect(!FileManager.default.fileExists(atPath: firstStage.stageDirectoryURL.path))

        let secondStage = try installer.prepareReplacement(
            extractedAppURL: extractedApp,
            targetAppURL: targetApp,
            installationDirectory: installDirectory,
            expectedVersion: version
        )
        try installer.commitPreparedReplacement(secondStage)
        installer.finishInstallation(secondStage)
        #expect(try readMarker(in: targetApp) == "new-version")
        let remainingNames = try FileManager.default.contentsOfDirectory(atPath: installDirectory.path)
        #expect(remainingNames == ["PinSnap.app"])
    }

    @Test(
        "SHA256 mismatch/missing, HTTP errors, and oversized responses reject extraction and keep original files"
    )
    func downloadIntegrityAndHTTPBoundaries() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeSignedApp(in: root, version: "0.2.0")
        let zipURL = try makeZip(from: app, in: root)

        let wrongSHA = String(repeating: "0", count: 64)
        let mismatchInstaller = makeInstaller(zipURL: zipURL)
        await expectError(.sha256Mismatch) {
            _ = try await mismatchInstaller.downloadAndExtract(
                update: makeUpdate(sha256: wrongSHA),
                workDirectory: root.appendingPathComponent("Mismatch")
            )
        }

        let missingSHAInstaller = makeInstaller(zipURL: zipURL)
        await expectError(.missingSHA256) {
            _ = try await missingSHAInstaller.downloadAndExtract(
                update: makeUpdate(sha256: nil),
                workDirectory: root.appendingPathComponent("Missing")
            )
        }

        let httpErrorInstaller = makeInstaller(zipURL: zipURL, status: 503)
        await expectError(.badHTTPStatus(503)) {
            _ = try await httpErrorInstaller.downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: zipURL))),
                workDirectory: root.appendingPathComponent("HTTP503")
            )
        }

        let oversized = UpdateInstaller(downloadHandler: { request, destination, _ in
            guard let url = request.url else { throw UpdateInstallError.invalidDownloadURL }
            let headers = ["Content-Length": String(UpdateInstaller.maxPackageByteCount + 1)]
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: headers
            ) else { throw UpdateInstallError.invalidDownloadResponse }
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("small-body".utf8).write(to: destination)
            return (destination, response)
        })
        await expectError(.packageTooLarge) {
            _ = try await oversized.downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: zipURL))),
                workDirectory: root.appendingPathComponent("Oversized")
            )
        }
    }

    @Test(
        "Any Bundle ID, version, or signature mismatch rejects install; symlinks escaping app dir are rejected"
    )
    func bundleIdentitySignatureAndSymlinkChecks() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let wrongIDApp = try makeSignedApp(
            in: root.appendingPathComponent("WrongID"),
            version: "0.2.0",
            bundleID: "com.attacker.other"
        )
        let wrongIDZip = try makeZip(from: wrongIDApp, in: root.appendingPathComponent("WrongIDZip"))
        await expectError(.appBundleIdentifierMismatch(
            expected: bundleID,
            actual: "com.attacker.other"
        )) {
            _ = try await makeInstaller(zipURL: wrongIDZip).downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: wrongIDZip))),
                workDirectory: root.appendingPathComponent("WorkID")
            )
        }

        let wrongVersionApp = try makeSignedApp(in: root.appendingPathComponent("WrongVer"), version: "0.3.0")
        let wrongVersionZip = try makeZip(from: wrongVersionApp, in: root.appendingPathComponent("WrongVerZip"))
        await expectError(.appBundleVersionMismatch(expected: "0.2.0", actual: "0.3.0")) {
            _ = try await makeInstaller(zipURL: wrongVersionZip).downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: wrongVersionZip))),
                workDirectory: root.appendingPathComponent("WorkVer")
            )
        }

        let tamperedApp = try makeSignedApp(in: root.appendingPathComponent("Tamper"), version: "0.2.0")
        try Data("tampered-after-sign".utf8).write(to: markerURL(in: tamperedApp))
        let tamperedZip = try makeZip(from: tamperedApp, in: root.appendingPathComponent("TamperZip"))
        await expectError(.signatureInvalid) {
            _ = try await makeInstaller(zipURL: tamperedZip).downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: tamperedZip))),
                workDirectory: root.appendingPathComponent("WorkTamper")
            )
        }

        let symlinkApp = try makeSignedApp(
            in: root.appendingPathComponent("Link"),
            version: "0.2.0",
            extraSymlink: true
        )
        let symlinkZip = try makeZip(from: symlinkApp, in: root.appendingPathComponent("LinkZip"))
        await expectError(.appBundleUnsafeSymlink) {
            _ = try await makeInstaller(zipURL: symlinkZip).downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: symlinkZip))),
                workDirectory: root.appendingPathComponent("WorkLink")
            )
        }
    }

    @Test("Broken bundle structure, missing executable, and non-executable binary report distinct errors")
    func bundleStructureAndExecutableErrors() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let nonExecutableApp = try makeSignedApp(in: root.appendingPathComponent("NonExec"), version: "0.2.0")
        let nonExecutable = nonExecutableApp.appendingPathComponent("Contents/MacOS/PinSnap")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExecutable.path)
        let nonExecutableZip = try makeZip(from: nonExecutableApp, in: root.appendingPathComponent("NonExecZip"))
        await expectError(.appBundleExecutableNotExecutable("PinSnap")) {
            _ = try await makeInstaller(zipURL: nonExecutableZip).downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: nonExecutableZip))),
                workDirectory: root.appendingPathComponent("WorkNonExec")
            )
        }

        try FileManager.default.removeItem(at: nonExecutable)
        let missingExecutableZip = try makeZip(
            from: nonExecutableApp,
            in: root.appendingPathComponent("MissingExecZip")
        )
        await expectError(.appBundleExecutableMissing("PinSnap")) {
            _ = try await makeInstaller(zipURL: missingExecutableZip).downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: missingExecutableZip))),
                workDirectory: root.appendingPathComponent("WorkMissingExec")
            )
        }
        let brokenPlistApp = try makeSignedApp(in: root.appendingPathComponent("BrokenPlist"), version: "0.2.0")
        try FileManager.default.removeItem(at: brokenPlistApp.appendingPathComponent("Contents/Info.plist"))
        let brokenPlistZip = try makeZip(from: brokenPlistApp, in: root.appendingPathComponent("BrokenPlistZip"))
        await expectError(.appBundleStructureInvalid) {
            _ = try await makeInstaller(zipURL: brokenPlistZip).downloadAndExtract(
                update: makeUpdate(sha256: sha256Hex(Data(contentsOf: brokenPlistZip))),
                workDirectory: root.appendingPathComponent("WorkBrokenPlist")
            )
        }
    }

    @Test(
        "ZIP central directory preflight rejects traversal, unknown top-level dirs, encrypted entries, zip-bomb claims"
    )
    func zipCentralDirectoryValidation() throws {
        let valid = centralEntry(name: "PinSnap.app/Contents/Info.plist", size: 100)
        try UpdateZipValidator.validateCentralDirectory(valid, maxExtractedBytes: 1000)

        let badNames = [
            "../evil", "PinSnap.app/../../evil", "/absolute", "PinSnap.app\\evil", "Other/file"
        ]
        for name in badNames {
            let data = centralEntry(name: name, size: 10)
            #expect(throws: (any Error).self) {
                try UpdateZipValidator.validateCentralDirectory(data, maxExtractedBytes: 1000)
            }
        }

        let oversized = centralEntry(name: "PinSnap.app/a", size: 600)
            + centralEntry(name: "PinSnap.app/b", size: 600)
        #expect(throws: UpdateInstallError.archiveTooLarge) {
            try UpdateZipValidator.validateCentralDirectory(oversized, maxExtractedBytes: 1000)
        }
        let encrypted = centralEntry(name: "PinSnap.app/a", size: 10, flags: 1)
        #expect(throws: UpdateInstallError.unsupportedArchive) {
            try UpdateZipValidator.validateCentralDirectory(encrypted, maxExtractedBytes: 1000)
        }
        #expect(throws: UpdateInstallError.invalidArchive) {
            try UpdateZipValidator.validateCentralDirectory(valid + Data([0]), maxExtractedBytes: 1000)
        }
    }

    @Test("When the target is a symlink, replacement is not attempted")
    func replacementPreconditions() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceApp = try makeSignedApp(in: root, version: "0.2.0")
        let realTarget = root.appendingPathComponent("Real.app", isDirectory: true)
        try FileManager.default.createDirectory(at: realTarget, withIntermediateDirectories: false)
        let installDirectory = root.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: installDirectory, withIntermediateDirectories: false)
        let linkedTarget = installDirectory.appendingPathComponent("PinSnap.app")
        try FileManager.default.createSymbolicLink(at: linkedTarget, withDestinationURL: realTarget)

        let installer = UpdateInstaller()
        let version = try #require(AppVersion(parsing: "0.2.0"))
        #expect(throws: UpdateInstallError.targetInvalid) {
            _ = try installer.prepareReplacement(
                extractedAppURL: sourceApp,
                targetAppURL: linkedTarget,
                installationDirectory: installDirectory,
                expectedVersion: version
            )
        }
    }
}

private extension UpdateInstallerTests {
    private func expectError(
        _ expected: UpdateInstallError,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Expected to throw \(expected), but the operation succeeded")
        } catch let error as UpdateInstallError {
            #expect(error == expected)
        } catch {
            Issue.record("Threw an unexpected error: \(error)")
        }
    }

    private func makeInstaller(zipURL: URL, status: Int = 200) -> UpdateInstaller {
        UpdateInstaller(downloadHandler: { _, destination, _ in
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: zipURL, to: destination)
            guard let url = URL(string: "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/test.zip"),
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            else { throw UpdateInstallError.invalidDownloadResponse }
            return (destination, response)
        })
    }

    private func makeUpdate(sha256: String?) throws -> ValidatedReleaseUpdate {
        var payload: [String: Any] = [
            "version": "0.2.0",
            "downloadURL": "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap-0.2.0.zip",
            "releaseNotesURL": "https://github.com/solarisbytes/PinSnap/releases/tag/v0.2.0"
        ]
        if let sha256 { payload["sha256"] = sha256 }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try UpdateManifestValidator.decodeAndValidate(data: data, repositorySlug: "solarisbytes/PinSnap")
    }

    private func makeSignedApp(
        in root: URL,
        version: String,
        bundleID: String? = nil,
        marker: String = "marker",
        extraSymlink: Bool = false
    ) throws -> URL {
        let app = root.appendingPathComponent("Source-\(UUID().uuidString)/PinSnap.app", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "PinSnap",
            "CFBundleIdentifier": bundleID ?? self.bundleID,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "1",
            "CFBundleName": "PinSnap"
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let executable = macOS.appendingPathComponent("PinSnap")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data(marker.utf8).write(to: markerURL(in: app))
        if extraSymlink {
            try FileManager.default.createSymbolicLink(
                atPath: app.appendingPathComponent("Contents/OutsideLink").path,
                withDestinationPath: "/etc/passwd"
            )
        }
        #expect(runTool("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", app.path]) == 0)
        return app
    }

    private func makeZip(from app: URL, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let zip = directory.appendingPathComponent("PinSnap-\(UUID().uuidString).zip")
        #expect(runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path]) == 0)
        return zip
    }

    private func markerURL(in app: URL) -> URL {
        app.appendingPathComponent("Contents/marker.txt")
    }

    private func readMarker(in app: URL) throws -> String {
        try String(data: Data(contentsOf: markerURL(in: app)), encoding: .utf8) ?? ""
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdateInstallerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func runTool(_ path: String, _ arguments: [String]) -> Int32 {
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

    func centralEntry(name: String, size: UInt32, flags: UInt16 = 0) -> Data {
        let nameData = Data(name.utf8)
        var data = Data(count: 46)
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            base.storeBytes(of: UInt32(0x0201_4B50).littleEndian, toByteOffset: 0, as: UInt32.self)
            base.storeBytes(of: flags.littleEndian, toByteOffset: 8, as: UInt16.self)
            base.storeBytes(of: size.littleEndian, toByteOffset: 24, as: UInt32.self)
            base.storeBytes(of: UInt16(nameData.count).littleEndian, toByteOffset: 28, as: UInt16.self)
        }
        data.append(nameData)
        return data
    }
}
