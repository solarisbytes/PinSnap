import CryptoKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct UpdateBundleVerifierTests {
    @Test("Executable permission check is based on owner execute bit, not sandbox access(X_OK)")
    func executablePermissionMatrix() throws {
        #expect(UpdateBundleVerifier.isExecutablePermissions(0o755))
        #expect(UpdateBundleVerifier.isExecutablePermissions(0o100))
        #expect(!UpdateBundleVerifier.isExecutablePermissions(0o644))
        #expect(!UpdateBundleVerifier.isExecutablePermissions(0o655))
        #expect(!UpdateBundleVerifier.isExecutablePermissions(0))

        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("PinSnap")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        #expect(UpdateBundleVerifier.executableState(at: executable) == .valid)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: executable.path)
        #expect(UpdateBundleVerifier.executableState(at: executable) == .notExecutable)

        let link = root.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: executable)
        #expect(UpdateBundleVerifier.executableState(at: link) == .missing)

        try FileManager.default.removeItem(at: executable)
        #expect(UpdateBundleVerifier.executableState(at: executable) == .missing)
    }

    @Test("Invalid CFBundleExecutable is reported as executable-invalid")
    func executableFieldInvalid() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("PinSnap.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "io.github.solarisbytes.PinSnap",
            "CFBundleShortVersionString": "0.2.0",
            "CFBundleExecutable": "Bad/Name"
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let version = try #require(AppVersion(parsing: "0.2.0"))

        #expect(throws: UpdateInstallError.appBundleExecutableInvalid) {
            try UpdateBundleVerifier.verify(
                at: app,
                expectedBundleID: "io.github.solarisbytes.PinSnap",
                expectedVersion: version
            )
        }
    }

    @Test("Directory nesting beyond the walk limit is reported as invalid structure")
    func deeplyNestedStructureRejected() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var current = root
        for index in 0 ..< 66 {
            current = current.appendingPathComponent("D\(index)", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)

        #expect(throws: UpdateInstallError.appBundleStructureInvalid) {
            try UpdateBundleVerifier.validateExtractedByteBudget(in: root, maxBytes: 1_000_000)
        }
    }

    @Test("Unparseable manifest display version reports invalid release version")
    func invalidReleaseVersionRejected() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Source/PinSnap.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("placeholder".utf8).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let zipURL = root.appendingPathComponent("PinSnap.zip")
        #expect(runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zipURL.path]) == 0)
        let sha256 = try SHA256.hash(data: Data(contentsOf: zipURL)).map { String(format: "%02x", $0) }.joined()
        let version = try #require(AppVersion(parsing: "0.2.0"))
        let downloadURL =
            try #require(URL(string: "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap.zip"))
        let notesURL = try #require(URL(string: "https://github.com/solarisbytes/PinSnap/releases/tag/v0.2.0"))
        let update = ValidatedReleaseUpdate(
            version: version,
            displayVersion: "not-a-version",
            tag: nil,
            downloadURL: downloadURL,
            releaseNotesURL: notesURL,
            notes: "",
            sha256: sha256,
            minimumSystemVersion: nil
        )
        let installer = UpdateInstaller(downloadHandler: { _, destination, _ in
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: zipURL, to: destination)
            let response = try #require(HTTPURLResponse(
                url: downloadURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ))
            return (destination, response)
        })

        do {
            _ = try await installer.downloadAndExtract(
                update: update,
                workDirectory: root.appendingPathComponent("Work")
            )
            Issue.record("Expected invalidReleaseVersion")
        } catch let error as UpdateInstallError {
            #expect(error == .invalidReleaseVersion("not-a-version"))
        }
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdateBundleVerifierTests-\(UUID().uuidString)", isDirectory: true)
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
