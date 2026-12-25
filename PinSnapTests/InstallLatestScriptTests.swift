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
        var env = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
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

    /// 制作一个最小、可通过 codesign --verify 的假 PinSnap.app 并打成 zip，用于隔离测试安装脚本。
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
        #expect(!siblings.contains { $0.hasPrefix(".PinSnap.app.") }, "不应遗留 staging/backup 临时目录，实际：\(siblings)")
    }

    @Test("脚本与 bash -s 管道安装到指定目录并做原子替换，第二参数指定 URL 优先于环境变量")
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
        #expect(directResult.status == 0, "安装失败 stderr: \(directResult.stderr)")

        let pipeDest = root.appendingPathComponent("pipe-dest", isDirectory: true)
        let pipeResult = try runBash(
            arguments: [pipeDest.path, zipURLString],
            environment: ["PINSNAP_NO_RESTART": "1", "PINSNAP_DOWNLOAD_URL": "file:///nonexistent/wrong.zip"],
            pipeScript: true
        )
        #expect(pipeResult.status == 0, "管道安装失败 stderr: \(pipeResult.stderr)")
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

    /// 通过 Bash 导出的函数环境变量注入桩函数：在 bash 进程内执行，不触发沙盒对临时脚本 execve 的限制。
    func funcEnv(_ name: String, _ body: String) -> [String: String] {
        ["BASH_FUNC_\(name)%%": "() {\n\(body)\n}"]
    }

    @Test("拒绝错误 Bundle ID 或 SHA256 不匹配的包，原有 App 与剪贴目标保持不变")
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
        #expect(verifiedResult.status == 0, "安装失败 stderr: \(verifiedResult.stderr)")
        let marker = dest.appendingPathComponent("PinSnap.app/Contents/marker.txt")
        #expect(try String(contentsOf: marker) == "verified-sha")
    }

    @Test("故障注入：暂存 cp 写失败时旧 App 完好且不遗留临时目录")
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

    @Test("故障注入：原子替换 mv 失败时回滚备份，原有健康 App 完好且不遗留临时目录")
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

    @Test("故障注入：旧进程拒绝退出时中止安装，绝不触碰目标包或真实进程（pgrep/pkill 全部为函数桩）")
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
        // 函数桩在 bash 内执行：pgrep 恒报存在（用 return 不用 exit），pkill 只写测试日志、绝不触碰真实进程
        env.merge(funcEnv("pgrep", "return 0")) { _, new in new }
        env.merge(funcEnv("pkill", "echo called >> \"$PKILL_LOG\"")) { _, new in new }

        let dest = root.appendingPathComponent("unkillable-dest", isDirectory: true)
        try installOriginalDummyApp(in: dest)
        let result = try runBash(arguments: [dest.path], environment: env)
        #expect(result.status != 0)
        #expect(result.stderr.contains("未在限定时间内退出"))
        try assertOriginalUntouched(in: dest)
        let log = try String(contentsOf: pkillLog, encoding: .utf8)
        #expect(log.contains("called"))
    }
}
