import CryptoKit
import Foundation
import Testing

@MainActor
struct VerifyReleaseScriptTests {
    private struct ScriptOutput {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private struct Fixture {
        let root: URL
        let urlLog: URL
        let digest: String

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func scriptURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Scripts/verify-release.sh")
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func makeFixture(
        version: String,
        isDraft: Bool = false,
        isPrerelease: Bool = false,
        manifestMutator: ((inout [String: Any]) -> Void)? = nil,
        fixedZipData: Data? = nil
    ) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-verify-release-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let versionedData = Data("versioned-zip-\(version)".utf8)
        let digest = sha256Hex(versionedData)
        let tag = "v\(version)"
        let repo = "solarisbytes/PinSnap"

        let releasePayload: [String: Any] = [
            "tagName": tag,
            "isDraft": isDraft,
            "isPrerelease": isPrerelease,
            "url": "https://github.com/\(repo)/releases/tag/\(tag)",
            "assets": [
                ["name": "PinSnap-\(version).zip"],
                ["name": "PinSnap.zip"],
                ["name": "update.json"],
                ["name": "install-latest.sh"]
            ]
        ]
        var manifestPayload: [String: Any] = [
            "version": version,
            "tag": tag,
            "minimumSystemVersion": "14.0",
            "downloadURL": "https://github.com/\(repo)/releases/download/\(tag)/PinSnap-\(version).zip",
            "releaseNotesURL": "https://github.com/\(repo)/releases/tag/\(tag)",
            "sha256": digest
        ]
        manifestMutator?(&manifestPayload)

        try JSONSerialization.data(withJSONObject: releasePayload)
            .write(to: root.appendingPathComponent("release.json"))
        try JSONSerialization.data(withJSONObject: manifestPayload)
            .write(to: root.appendingPathComponent("update.json"))
        try versionedData.write(to: root.appendingPathComponent("versioned.zip"))
        try (fixedZipData ?? versionedData).write(to: root.appendingPathComponent("fixed.zip"))

        return Fixture(
            root: root,
            urlLog: root.appendingPathComponent("curl-urls.log"),
            digest: digest
        )
    }

    private static let stubCurlBody = """
    out=""
    url=""
    prev=""
    for arg in "$@"; do
        if [ "$prev" = "-o" ]; then
            out="$arg"
        elif [[ "$arg" == https://* ]]; then
            url="$arg"
        fi
        prev="$arg"
    done
    echo "$url" >> "$STUB_URL_LOG"
    case "$url" in
        */update.json) /bin/cp "$STUB_ROOT/update.json" "$out" ;;
        */PinSnap.zip) /bin/cp "$STUB_ROOT/fixed.zip" "$out" ;;
        */PinSnap-*.zip) /bin/cp "$STUB_ROOT/versioned.zip" "$out" ;;
        *) echo "unexpected curl url: $url" >&2; return 1 ;;
    esac
    """

    private func bashFunc(_ name: String, _ body: String) -> [String: String] {
        ["BASH_FUNC_\(name)%%": "() {\n\(body)\n}"]
    }

    private func runVerifyRelease(arguments: [String], fixture: Fixture) throws -> ScriptOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL().path] + arguments

        var env = ProcessInfo.processInfo.environment
            .merging(bashFunc("gh", "/bin/cat \"$STUB_ROOT/release.json\"")) { _, new in new }
            .merging(bashFunc("curl", Self.stubCurlBody)) { _, new in new }
        env["STUB_ROOT"] = fixture.root.path
        env["STUB_URL_LOG"] = fixture.urlLog.path
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return ScriptOutput(
            status: process.terminationStatus,
            stdout: String(bytes: outData, encoding: .utf8) ?? "",
            stderr: String(bytes: errData, encoding: .utf8) ?? ""
        )
    }

    @Test("Stable release verification checks manifest fields, both zip assets, and reports full summary")
    func stableReleaseAcceptanceVerifiesManifestAndBothZips() throws {
        let fixture = try makeFixture(version: "0.8.0")
        defer { fixture.cleanup() }

        let result = try runVerifyRelease(arguments: ["v0.8.0"], fixture: fixture)
        #expect(result.status == 0, "stderr: \(result.stderr)")
        #expect(result.stdout.contains("Tag:      v0.8.0 (stable)"))
        #expect(result.stdout.contains("Version:  0.8.0 (min macOS 14.0)"))
        #expect(result.stdout.contains("Assets:   PinSnap-0.8.0.zip, PinSnap.zip, install-latest.sh, update.json"))
        #expect(result.stdout.contains(fixture.digest))

        let urls = try String(contentsOf: fixture.urlLog, encoding: .utf8)
        #expect(urls.contains("/releases/latest/download/update.json"))
        #expect(urls.contains("/releases/download/v0.8.0/PinSnap-0.8.0.zip"))
        #expect(urls.contains("/releases/latest/download/PinSnap.zip"))
    }

    @Test("Prerelease verification uses tag-scoped update.json and PinSnap.zip URLs")
    func prereleaseUsesTagSpecificManifestAndFixedZip() throws {
        let fixture = try makeFixture(version: "0.9.0-beta.1", isPrerelease: true)
        defer { fixture.cleanup() }

        let result = try runVerifyRelease(arguments: ["v0.9.0-beta.1"], fixture: fixture)
        #expect(result.status == 0, "stderr: \(result.stderr)")
        #expect(result.stdout.contains("Tag:      v0.9.0-beta.1 (prerelease)"))

        let urls = try String(contentsOf: fixture.urlLog, encoding: .utf8)
        #expect(urls.contains("/releases/download/v0.9.0-beta.1/update.json"))
        #expect(urls.contains("/releases/download/v0.9.0-beta.1/PinSnap.zip"))
        #expect(!urls.contains("/releases/latest/"))
    }

    @Test("Verification fails when update.json lacks releaseNotesURL or has invalid minimumSystemVersion")
    func rejectsInvalidReleaseNotesURLAndMinimumSystemVersion() throws {
        let missingNotes = try makeFixture(version: "0.8.0", manifestMutator: { manifest in
            manifest.removeValue(forKey: "releaseNotesURL")
        })
        defer { missingNotes.cleanup() }

        let missingResult = try runVerifyRelease(arguments: ["v0.8.0"], fixture: missingNotes)
        #expect(missingResult.status != 0)
        #expect(missingResult.stderr.contains("releaseNotesURL"))

        let badMinOS = try makeFixture(version: "0.8.0", manifestMutator: { manifest in
            manifest["minimumSystemVersion"] = "macOS-14"
        })
        defer { badMinOS.cleanup() }

        let badMinResult = try runVerifyRelease(arguments: ["v0.8.0"], fixture: badMinOS)
        #expect(badMinResult.status != 0)
        #expect(badMinResult.stderr.contains("minimumSystemVersion"))
    }

    @Test("Verification fails when fixed PinSnap.zip SHA256 does not match update.json")
    func rejectsCorruptedFixedPinSnapZip() throws {
        let fixture = try makeFixture(version: "0.8.0", fixedZipData: Data("corrupted-fixed-zip".utf8))
        defer { fixture.cleanup() }

        let result = try runVerifyRelease(arguments: ["v0.8.0"], fixture: fixture)
        #expect(result.status != 0)
        #expect(result.stderr.contains("downloaded PinSnap.zip SHA256"))
    }

    @Test("Verification fails on draft release and invalid repository slug")
    func rejectsDraftReleaseAndInvalidRepositorySlug() throws {
        let draftFixture = try makeFixture(version: "0.8.0", isDraft: true)
        defer { draftFixture.cleanup() }

        let draftResult = try runVerifyRelease(arguments: ["v0.8.0"], fixture: draftFixture)
        #expect(draftResult.status != 0)
        #expect(draftResult.stderr.contains("draft"))

        let badSlugResult = try runVerifyRelease(arguments: ["v0.8.0", "bad repo slug"], fixture: draftFixture)
        #expect(badSlugResult.status != 0)
        #expect(badSlugResult.stderr.contains("owner/repo"))
    }
}
