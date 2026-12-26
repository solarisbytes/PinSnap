import CryptoKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct InstallLatestScriptTests {
    struct ScriptResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private func repoScriptURL() throws -> URL {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = root.appendingPathComponent("Scripts/install-latest.sh")
        #expect(FileManager.default.fileExists(atPath: script.path))
        return script
    }

    func runBash(
        script: URL? = nil,
        arguments: [String],
        environment: [String: String],
        pipeScript: Bool = false
    ) throws -> ScriptResult {
        let scriptURL = try script ?? repoScriptURL()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = pipeScript ? ["-s", "--"] + arguments : [scriptURL.path] + arguments
        let defaultStub = ["BASH_FUNC_tccutil%%": "() { :; }"]
        var env = ProcessInfo.processInfo.environment
            .merging(defaultStub) { _, new in new }
            .merging(environment) { _, new in new }
        if pipeScript { env["BASH_ENV"] = nil }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        if pipeScript {
            let inputPipe = Pipe()
            process.standardInput = inputPipe
            let scriptData = try Data(contentsOf: scriptURL)
            try process.run()
            inputPipe.fileHandleForWriting.write(scriptData)
            inputPipe.fileHandleForWriting.closeFile()
        } else {
            try process.run()
        }
        process.waitUntilExit()

        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return ScriptResult(status: process.terminationStatus, stdout: out, stderr: err)
    }

    func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapInstallScriptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func runTool(_ executable: String, _ args: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Builds a minimal fake PinSnap.app that passes codesign --verify and zips it for isolated install-script tests.
    func makeFakeAppZip(
        in root: URL,
        version: String,
        marker: String,
        bundleID: String = "io.github.solarisbytes.PinSnap"
    ) throws -> URL {
        let bundleRoot = root.appendingPathComponent("bundle-\(version)", isDirectory: true)
        let app = bundleRoot.appendingPathComponent("PinSnap.app", isDirectory: true)
        let macOSDir = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "PinSnap",
            "CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "1",
            "CFBundleName": "PinSnap"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: app.appendingPathComponent("Contents/Info.plist"))
        let executableURL = macOSDir.appendingPathComponent("PinSnap")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executableURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)
        try Data(marker.utf8).write(to: app.appendingPathComponent("Contents/marker.txt"))

        let signStatus = try runTool("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", app.path])
        #expect(signStatus == 0)
        let zipURL = root.appendingPathComponent("PinSnap-\(version).zip")
        let zipStatus = try runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zipURL.path])
        #expect(zipStatus == 0)
        return zipURL
    }

    func installOriginalDummyApp(in destDir: URL) throws {
        let originalApp = destDir.appendingPathComponent("PinSnap.app/Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: originalApp, withIntermediateDirectories: true)
        try Data("healthy-original-binary".utf8).write(to: originalApp.appendingPathComponent("PinSnap"))
    }

    func assertOriginalUntouched(in destDir: URL) throws {
        let marker = destDir.appendingPathComponent("PinSnap.app/Contents/MacOS/PinSnap")
        let content = try String(data: Data(contentsOf: marker), encoding: .utf8)
        #expect(content == "healthy-original-binary")
        let siblings = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
        #expect(
            !siblings.contains { $0.hasPrefix(".PinSnap.app.") },
            "No staging/backup temporary directories should remain; actual: \(siblings)"
        )
    }

    @Test(
        "Script and bash -s pipe install atomically; second argument URL beats env var"
    )
    func installsVerifiedBundleAtomicallyViaDirectAndPipeModes() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try makeFakeAppZip(in: root, version: "0.2.0", marker: "new-release-binary")
        let zipURLString = zip.absoluteString

        let directDest = root.appendingPathComponent("direct-dest", isDirectory: true)
        try installOriginalDummyApp(in: directDest)
        let directResult = try runBash(
            arguments: [directDest.path],
            environment: ["PINSNAP_NO_RESTART": "1", "PINSNAP_DOWNLOAD_URL": zipURLString]
        )
        #expect(directResult.status == 0, "Install failed stderr: \(directResult.stderr)")

        let pipeDest = root.appendingPathComponent("pipe-dest", isDirectory: true)
        let pipeResult = try runBash(
            arguments: [pipeDest.path, zipURLString],
            environment: ["PINSNAP_NO_RESTART": "1", "PINSNAP_DOWNLOAD_URL": "file:///nonexistent/wrong.zip"],
            pipeScript: true
        )
        #expect(pipeResult.status == 0, "Pipe install failed stderr: \(pipeResult.stderr)")
        #expect(!pipeResult.stdout.contains("nonexistent"))

        for dest in [directDest, pipeDest] {
            let binary = dest.appendingPathComponent("PinSnap.app/Contents/MacOS/PinSnap")
            let markerContent = try String(
                contentsOf: dest.appendingPathComponent("PinSnap.app/Contents/marker.txt"),
                encoding: .utf8
            )
            _ = binary
            #expect(markerContent == "new-release-binary")
            #expect(FileManager.default
                .fileExists(atPath: dest.appendingPathComponent("PinSnap.app/Contents/marker.txt").path))
            let verifyStatus = try runTool(
                "/usr/bin/codesign",
                ["--verify", "--deep", "--strict", dest.appendingPathComponent("PinSnap.app").path]
            )
            #expect(verifyStatus == 0)
            let info = try PropertyListSerialization.propertyList(
                from: Data(contentsOf: dest.appendingPathComponent("PinSnap.app/Contents/Info.plist")),
                options: [],
                format: nil
            ) as? [String: Any]
            #expect(info?["CFBundleShortVersionString"] as? String == "0.2.0")
        }
    }

    /// Injects stub functions via Bash-exported function environment variables: they run inside bash and avoid sandbox
    /// execve restrictions on temporary scripts.
    func funcEnv(_ name: String, _ body: String) -> [String: String] {
        ["BASH_FUNC_\(name)%%": "() {\n\(body)\n}"]
    }

    @Test(
        "Rejects wrong Bundle ID or SHA256 mismatch while keeping existing app and clipboard target"
    )
    func rejectsUnexpectedBundleIDAndChecksumMismatch() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let wrongBundleZip = try makeFakeAppZip(
            in: root,
            version: "0.2.0",
            marker: "wrong-bundle",
            bundleID: "com.example.not-pinsnap"
        )
        let dest = root.appendingPathComponent("security-dest", isDirectory: true)
        try installOriginalDummyApp(in: dest)

        let wrongBundleResult = try runBash(
            arguments: [dest.path, wrongBundleZip.absoluteString],
            environment: ["PINSNAP_NO_RESTART": "1"]
        )
        #expect(wrongBundleResult.status != 0)
        #expect(wrongBundleResult.stderr.contains("Bundle ID"))
        try assertOriginalUntouched(in: dest)

        let goodZip = try makeFakeAppZip(in: root, version: "0.2.1", marker: "verified-sha")
        let mismatchResult = try runBash(
            arguments: [dest.path, goodZip.absoluteString],
            environment: [
                "PINSNAP_NO_RESTART": "1",
                "PINSNAP_SHA256": String(repeating: "0", count: 64)
            ]
        )
        #expect(mismatchResult.status != 0)
        #expect(mismatchResult.stderr.contains("SHA256"))
        try assertOriginalUntouched(in: dest)

        let zipData = try Data(contentsOf: goodZip)
        let digest = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        let verifiedResult = try runBash(
            arguments: [dest.path, goodZip.absoluteString],
            environment: [
                "PINSNAP_NO_RESTART": "1",
                "PINSNAP_SHA256": digest
            ]
        )
        #expect(verifiedResult.status == 0, "Install failed stderr: \(verifiedResult.stderr)")
        let marker = dest.appendingPathComponent("PinSnap.app/Contents/marker.txt")
        #expect(try String(contentsOf: marker) == "verified-sha")
    }

    @Test("Fault injection: a staging cp write failure leaves the old app intact and no temporary directories behind")
    func stagingCopyFailurePreservesOriginalApp() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try makeFakeAppZip(in: root, version: "0.2.0", marker: "new-release-binary")
        let binEnv = funcEnv("cp", """
        for arg in "$@"; do
            case "$arg" in
                *.PinSnap.app.staging.*) echo "simulated ENOSPC" >&2; return 1 ;;
            esac
        done
        /bin/cp "$@"
        """)

        let dest = root.appendingPathComponent("cp-fail-dest", isDirectory: true)
        try installOriginalDummyApp(in: dest)
        var env = [
            "PINSNAP_NO_RESTART": "1",
            "PINSNAP_DOWNLOAD_URL": zip.absoluteString
        ]
        env.merge(binEnv) { _, new in new }
        let result = try runBash(arguments: [dest.path], environment: env)
        #expect(result.status != 0)
        #expect(result.stderr.contains("simulated ENOSPC"))
        try assertOriginalUntouched(in: dest)
    }

    @Test(
        "Fault injection: failed replacement mv rolls back backup and leaves healthy app intact"
    )
    func swapMoveFailureRollsBackOriginalApp() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try makeFakeAppZip(in: root, version: "0.2.0", marker: "new-release-binary")
        let mvEnv = funcEnv("mv", """
        last=""
        isStageMove=0
        for arg in "$@"; do
            last="$arg"
            case "$arg" in
                *.PinSnap.app.staging.*) isStageMove=1 ;;
            esac
        done
        case "$last" in
            */PinSnap.app)
                if [ "$isStageMove" -eq 1 ]; then
                    echo "simulated mv failure on swap" >&2
                    return 1
                fi ;;
        esac
        /bin/mv "$@"
        """)

        let dest = root.appendingPathComponent("mv-fail-dest", isDirectory: true)
        try installOriginalDummyApp(in: dest)
        var env = [
            "PINSNAP_NO_RESTART": "1",
            "PINSNAP_DOWNLOAD_URL": zip.absoluteString
        ]
        env.merge(mvEnv) { _, new in new }
        let result = try runBash(arguments: [dest.path], environment: env)
        #expect(result.status != 0)
        #expect(result.stderr.contains("simulated mv failure"))
        try assertOriginalUntouched(in: dest)
    }

    @Test(
        "Fault injection: old process refusing exit aborts install without touching bundle or real processes"
    )
    func unkillableProcessAbortsBeforeTouchingTarget() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try makeFakeAppZip(in: root, version: "0.2.0", marker: "new-release-binary")
        let pkillLog = root.appendingPathComponent("pkill-calls.log")
        var env = [
            "PKILL_LOG": pkillLog.path,
            "PINSNAP_NO_RESTART": "0",
            "PINSNAP_QUIT_WAIT_TICKS": "2",
            "PINSNAP_DOWNLOAD_URL": zip.absoluteString
        ]
        // Function stubs run inside bash: pgrep always reports presence (return, not exit), and pkill only writes a
        // test log and never touches real processes
        env.merge(funcEnv("pgrep", "return 0")) { _, new in new }
        env.merge(funcEnv("pkill", "echo called >> \"$PKILL_LOG\"")) { _, new in new }

        let dest = root.appendingPathComponent("unkillable-dest", isDirectory: true)
        try installOriginalDummyApp(in: dest)
        let result = try runBash(arguments: [dest.path], environment: env)
        #expect(result.status != 0)
        #expect(result.stderr.contains("did not exit within the time limit"))
        try assertOriginalUntouched(in: dest)
        let log = try String(contentsOf: pkillLog, encoding: .utf8)
        #expect(log.contains("called"))
    }
}
