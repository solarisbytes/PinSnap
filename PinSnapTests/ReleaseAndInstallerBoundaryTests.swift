import CryptoKit
import Foundation
@testable import PinSnap
import Testing

private func packageScriptURL() throws -> URL {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    return root.appendingPathComponent("Scripts/package-release.sh")
}

private func bashFunc(_ name: String, _ body: String) -> [String: String] {
    ["BASH_FUNC_\(name)%%": "() {\n\(body)\n}"]
}

extension InstallLatestScriptTests {
    private static let officialZipURL = "https://github.com/solarisbytes/PinSnap/releases/latest/download/PinSnap.zip"

    private func officialCurlEnv(zip: URL, manifest: URL, extra: [String: String] = [:]) -> [String: String] {
        let curlBody = """
        out=""
        prev=""
        for arg in "$@"; do
            if [ "$prev" = "-o" ]; then out="$arg"; fi
            prev="$arg"
        done
        case "$out" in
            *PinSnap.zip) /bin/cp "$STUB_ZIP" "$out" ;;
            *update.json) /bin/cp "$STUB_MANIFEST" "$out" ;;
            *) echo "unexpected curl output: $out" >&2; return 1 ;;
        esac
        """
        var env = bashFunc("curl", curlBody)
        env.merge([
            "STUB_ZIP": zip.path,
            "STUB_MANIFEST": manifest.path,
            "PINSNAP_DOWNLOAD_URL": Self.officialZipURL,
            "PINSNAP_MANIFEST_URL": "https://github.com/solarisbytes/PinSnap/releases/latest/download/update.json",
            "PINSNAP_NO_RESTART": "1",
            "PINSNAP_SHA256": "",
            "PINSNAP_EXPECTED_VERSION": ""
        ]) { _, new in new }
        env.merge(extra) { _, new in new }
        return env
    }

    @Test("Official install fails closed when update.json lacks sha256 or version without touching the existing app")
    func officialManifestMissingFieldsAbortsInstall() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try makeFakeAppZip(in: root, version: "0.2.0", marker: "official-candidate")
        let manifestURL = root.appendingPathComponent("update.json")
        let dest = root.appendingPathComponent("official-missing-dest", isDirectory: true)
        try installOriginalDummyApp(in: dest)

        for manifestJSON in [
            "{\"version\":\"0.2.0\"}",
            "{\"sha256\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"}",
            "{}"
        ] {
            try Data(manifestJSON.utf8).write(to: manifestURL)
            let result = try runBash(
                arguments: [dest.path],
                environment: officialCurlEnv(zip: zip, manifest: manifestURL)
            )
            #expect(result.status != 0)
            #expect(result.stderr.contains("missing a valid sha256 or version"))
            try assertOriginalUntouched(in: dest)
        }
    }

    @Test(
        "Official install proceeds only after version checks and removes quarantine only after official validation"
    )
    func officialManifestVersionAndQuarantinePolicy() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try makeFakeAppZip(in: root, version: "0.2.0", marker: "official-good")
        let digest = try SHA256.hash(data: Data(contentsOf: zip))
            .map { String(format: "%02x", $0) }.joined()
        let manifestURL = root.appendingPathComponent("update.json")
        let dest = root.appendingPathComponent("official-version-dest", isDirectory: true)
        try installOriginalDummyApp(in: dest)

        try Data("{\"version\":\"0.3.0\",\"sha256\":\"\(digest)\"}".utf8).write(to: manifestURL)
        let mismatch = try runBash(
            arguments: [dest.path],
            environment: officialCurlEnv(zip: zip, manifest: manifestURL)
        )
        #expect(mismatch.status != 0)
        #expect(mismatch.stderr.contains("does not match manifest version"))
        try assertOriginalUntouched(in: dest)

        try Data("{\"version\":\"0.2.0\",\"sha256\":\"\(digest)\"}".utf8).write(to: manifestURL)
        let xattrLog = root.appendingPathComponent("xattr.log").path
        var env = officialCurlEnv(
            zip: zip,
            manifest: manifestURL,
            extra: ["XATTR_LOG": xattrLog]
        )
        env.merge(bashFunc("xattr", "echo called >> \"$XATTR_LOG\"")) { _, new in new }
        let success = try runBash(arguments: [dest.path], environment: env)
        #expect(success.status == 0, "Official install failed stderr: \(success.stderr)")
        #expect(FileManager.default.fileExists(atPath: xattrLog))
        #expect(try String(contentsOf: dest.appendingPathComponent("PinSnap.app/Contents/marker.txt")) ==
            "official-good")
    }
}

@MainActor
struct ReleasePolicyScriptTests {
    private struct PolicyBundleFixture {
        let root: URL
        let app: URL
        let valid: [String: Any]
    }

    private struct PolicyLeakCase {
        let contents: Data
        var createBinary: Bool = true
        var nmOutput: String = ""
        var extraEnv: [String: String] = [:]
        var expectedError: String = "local path residue"
    }

    @Test(
        "Release policy gate accepts valid bundles and rejects missing entitlements, ad-hoc, or arch"
    )
    func releasePolicyAcceptsOnlyExpectedBundle() throws {
        let fixture = try makePolicyBundle(name: "Policy.app")
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        #expect(try runPolicy(app: fixture.app, root: fixture.root, entitlements: fixture.valid).status == 0)

        var missingNetwork = fixture.valid
        missingNetwork["com.apple.security.network.client"] = false
        let networkResult = try runPolicy(app: fixture.app, root: fixture.root, entitlements: missingNetwork)
        #expect(networkResult.status != 0)
        #expect(networkResult.stderr.contains("network.client"))

        var missingNetworkServer = fixture.valid
        missingNetworkServer.removeValue(forKey: "com.apple.security.network.server")
        let missingNetworkServerResult = try runPolicy(
            app: fixture.app,
            root: fixture.root,
            entitlements: missingNetworkServer
        )
        #expect(missingNetworkServerResult.status != 0)
        #expect(missingNetworkServerResult.stderr.contains("network.server"))

        var falseNetworkServer = fixture.valid
        falseNetworkServer["com.apple.security.network.server"] = false
        let falseNetworkServerResult = try runPolicy(
            app: fixture.app,
            root: fixture.root,
            entitlements: falseNetworkServer
        )
        #expect(falseNetworkServerResult.status != 0)
        #expect(falseNetworkServerResult.stderr.contains("network.server"))

        var debugEntitled = fixture.valid
        debugEntitled["com.apple.security.get-task-allow"] = true
        let taskAllow = try runPolicy(app: fixture.app, root: fixture.root, entitlements: debugEntitled)
        #expect(taskAllow.status != 0)
        #expect(taskAllow.stderr.contains("get-task-allow"))

        var noSandbox = fixture.valid
        noSandbox["com.apple.security.app-sandbox"] = false
        #expect(try runPolicy(app: fixture.app, root: fixture.root, entitlements: noSandbox).status != 0)
        #expect(try runPolicy(
            app: fixture.app, root: fixture.root, entitlements: fixture.valid, signatureFlags: "flags=0x0"
        ).status != 0)
        #expect(try runPolicy(
            app: fixture.app, root: fixture.root, entitlements: fixture.valid, archs: "arm64"
        ).status != 0)
    }

    @Test("Release policy gate blocks local paths, runner directories, HOME, nm symbol tables, and missing main binary")
    func releasePolicyRejectsPathLeaksAndMissingBinary() throws {
        let fixture = try makePolicyBundle(name: "PolicyLeak.app")
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let cases: [PolicyLeakCase] = [
            .init(contents: Data("stub /Users/example/project/PinSnap.swift".utf8)),
            .init(contents: Data("stub actions-runners/pinsnap".utf8)),
            .init(contents: Data("stub /opt/custom-home/work".utf8), extraEnv: ["HOME": "/opt/custom-home"]),
            .init(
                contents: Data("clean-binary".utf8),
                nmOutput: "00000000 s ___profc_/opt/custom-home/App.swift",
                extraEnv: ["HOME": "/opt/custom-home"]
            ),
            .init(contents: Data(), createBinary: false, expectedError: "missing main binary")
        ]
        for testCase in cases {
            let result = try runPolicy(
                app: fixture.app,
                root: fixture.root,
                entitlements: fixture.valid,
                binaryContents: testCase.contents,
                createBinary: testCase.createBinary,
                nmOutput: testCase.nmOutput,
                extraEnv: testCase.extraEnv
            )
            #expect(result.status != 0)
            #expect(result.stderr.contains(testCase.expectedError))
        }
    }

    private func makePolicyBundle(name: String) throws -> PolicyBundleFixture {
        let root = try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: URL(fileURLWithPath: "/tmp"),
            create: true
        )
        let app = root.appendingPathComponent(name, isDirectory: true)
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleIdentifier": "io.github.solarisbytes.PinSnap",
            "PinSnapReleaseChannel": "YES"
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let valid: [String: Any] = [
            "com.apple.security.app-sandbox": true,
            "com.apple.security.network.client": true,
            "com.apple.security.network.server": true
        ]
        return PolicyBundleFixture(root: root, app: app, valid: valid)
    }

    private func runPolicy(
        app: URL,
        root: URL,
        entitlements: [String: Any],
        signatureFlags: String = "flags=0x2(adhoc)",
        archs: String = "arm64 x86_64",
        binaryContents: Data = Data("clean-binary".utf8),
        createBinary: Bool = true,
        nmOutput: String = "",
        extraEnv: [String: String] = [:]
    ) throws -> (status: Int32, stderr: String) {
        let macOSDir = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let binaryURL = macOSDir.appendingPathComponent("PinSnap")
        if createBinary {
            try binaryContents.write(to: binaryURL)
        } else {
            try? FileManager.default.removeItem(at: binaryURL)
        }
        let plistURL = root.appendingPathComponent("entitlements-\(UUID().uuidString).plist")
        try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
            .write(to: plistURL)
        defer { try? FileManager.default.removeItem(at: plistURL) }

        let codesignBody = """
        if [ "$1" = "--verify" ]; then return 0; fi
        if [ "$1" = "-dv" ]; then printf '%s\\n' "$STUB_SIGNATURE_FLAGS"; return 0; fi
        if [ "$1" = "-d" ]; then /bin/cat "$STUB_ENTITLEMENTS"; return 0; fi
        return 1
        """
        var env = bashFunc("codesign", codesignBody)
        env.merge(bashFunc("lipo", "printf '%s\\n' \"$STUB_ARCHS\"")) { _, new in new }
        env.merge(bashFunc(
            "nm",
            "if [ -n \"$STUB_NM_OUTPUT\" ]; then printf '%s\\n' \"$STUB_NM_OUTPUT\"; fi"
        )) { _, new in new }
        env.merge([
            "STUB_ENTITLEMENTS": plistURL.path,
            "STUB_SIGNATURE_FLAGS": signatureFlags,
            "STUB_ARCHS": archs,
            "STUB_NM_OUTPUT": nmOutput
        ]) { _, new in new }
        env.merge(extraEnv) { _, new in new }

        let scriptURL = try packageScriptURL()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path, "--verify-app-policy", app.path]
        process.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = Pipe()
        try process.run()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: errorData, encoding: .utf8) ?? "")
    }
}
