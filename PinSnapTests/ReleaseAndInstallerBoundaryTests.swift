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

    @Test("官方安装遇到 update.json 缺少 sha256 或 version 时 fail-closed，不触碰原应用")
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
            #expect(result.stderr.contains("缺少有效的 sha256 或 version"))
            try assertOriginalUntouched(in: dest)
        }
    }

    @Test("官方安装校验版本一致后才放行，并通过官方校验时才移除 quarantine")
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
        #expect(mismatch.stderr.contains("与清单版本"))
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
        #expect(success.status == 0, "官方安装失败 stderr: \(success.stderr)")
        #expect(FileManager.default.fileExists(atPath: xattrLog))
        #expect(try String(contentsOf: dest.appendingPathComponent("PinSnap.app/Contents/marker.txt")) ==
            "official-good")
    }
}

@MainActor
struct ReleasePolicyScriptTests {
    @Test("发布策略门禁接受合法包，并拒绝缺 network.client、get-task-allow、非 ad hoc 或缺架构")
    func releasePolicyAcceptsOnlyExpectedBundle() throws {
        let root = try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: URL(fileURLWithPath: "/tmp"),
            create: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Policy.app", isDirectory: true)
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
            "com.apple.security.network.client": true
        ]
        #expect(try runPolicy(app: app, root: root, entitlements: valid).status == 0)

        var missingNetwork = valid
        missingNetwork["com.apple.security.network.client"] = false
        let networkResult = try runPolicy(app: app, root: root, entitlements: missingNetwork)
        #expect(networkResult.status != 0)
        #expect(networkResult.stderr.contains("network.client"))

        var debugEntitled = valid
        debugEntitled["com.apple.security.get-task-allow"] = true
        let taskAllow = try runPolicy(app: app, root: root, entitlements: debugEntitled)
        #expect(taskAllow.status != 0)
        #expect(taskAllow.stderr.contains("get-task-allow"))

        var noSandbox = valid
        noSandbox["com.apple.security.app-sandbox"] = false
        #expect(try runPolicy(app: app, root: root, entitlements: noSandbox).status != 0)
        #expect(try runPolicy(
            app: app, root: root, entitlements: valid, signatureFlags: "flags=0x0"
        ).status != 0)
        #expect(try runPolicy(
            app: app, root: root, entitlements: valid, archs: "arm64"
        ).status != 0)

        let leakedResult = try runPolicy(
            app: app,
            root: root,
            entitlements: valid,
            binaryContents: Data("stub /Users/example/project/PinSnap.swift".utf8)
        )
        #expect(leakedResult.status != 0)
        #expect(leakedResult.stderr.contains("本机路径残留"))
    }

    private func runPolicy(
        app: URL,
        root: URL,
        entitlements: [String: Any],
        signatureFlags: String = "flags=0x2(adhoc)",
        archs: String = "arm64 x86_64",
        binaryContents: Data = Data("clean-binary".utf8)
    ) throws -> (status: Int32, stderr: String) {
        let macOSDir = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try binaryContents.write(to: macOSDir.appendingPathComponent("PinSnap"))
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
        env.merge([
            "STUB_ENTITLEMENTS": plistURL.path,
            "STUB_SIGNATURE_FLAGS": signatureFlags,
            "STUB_ARCHS": archs
        ]) { _, new in new }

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
