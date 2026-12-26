import Foundation
@testable import PinSnap
import Testing

@MainActor
struct VersionConsistencyTests {
    @Test("package-release rejects versions inconsistent with project.yml or invalid build numbers")
    func packageScriptEnforcesProjectVersionSource() throws {
        let rootURL = repoRoot()
        let script = rootURL.appendingPathComponent("Scripts/package-release.sh")
        let projectURL = rootURL.appendingPathComponent("project.yml")
        let projectText = try String(contentsOf: projectURL, encoding: .utf8)
        let marketing = try #require(value(for: "MARKETING_VERSION", in: projectText))
        let build = try #require(value(for: "CURRENT_PROJECT_VERSION", in: projectText))
        #expect(!marketing.isEmpty)
        #expect(Int(build) != nil)

        let runner = InstallLatestScriptTests()
        let writableTemp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: writableTemp) }
        let bashEnvironment = ["TMPDIR": writableTemp.path + "/"]
        let matching = try runner.runBash(
            script: script,
            arguments: ["--verify-project-version", marketing],
            environment: bashEnvironment
        )
        #expect(matching.status == 0)

        let mismatched = try runner.runBash(
            script: script,
            arguments: ["--verify-project-version", "9.9.9"],
            environment: bashEnvironment
        )
        #expect(mismatched.status != 0)
        #expect(mismatched.stderr.contains("MARKETING_VERSION"))

        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let badBuildProject = tempRoot.appendingPathComponent("project.yml")
        let badBuildText = projectText.replacingOccurrences(
            of: "CURRENT_PROJECT_VERSION: \"\(build)\"",
            with: "CURRENT_PROJECT_VERSION: \"not-a-number\""
        )
        try badBuildText.write(to: badBuildProject, atomically: true, encoding: .utf8)
        let badBuild = try runner.runBash(
            script: script,
            arguments: ["--verify-project-version", marketing, badBuildProject.path],
            environment: bashEnvironment
        )
        #expect(badBuild.status != 0)
        #expect(badBuild.stderr.contains("CURRENT_PROJECT_VERSION"))
    }

    @Test("The local install script invoked by make install automatically relaunches the target app after replacement")
    func localInstallScriptRelaunchesInstalledApp() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let scriptsDir = tempRoot.appendingPathComponent("Scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        let installScript = scriptsDir.appendingPathComponent("install.sh")
        try FileManager.default.copyItem(at: repoRoot().appendingPathComponent("Scripts/install.sh"), to: installScript)

        let fakeBuild = scriptsDir.appendingPathComponent("build.sh")
        let fakeBuildBody = """
        set -euo pipefail
        APP_DIR="$DERIVED_DATA_PATH/Build/Products/Release/PinSnap.app/Contents"
        mkdir -p "$APP_DIR/MacOS"
        printf 'fake binary' > "$APP_DIR/MacOS/PinSnap"
        printf '%s' '<plist><dict><key>CFBundleShortVersionString</key>' > "$APP_DIR/Info.plist"
        printf '%s' '<string>0.2.0</string></dict></plist>' >> "$APP_DIR/Info.plist"
        """
        try fakeBuildBody.write(to: fakeBuild, atomically: true, encoding: .utf8)

        let openLog = tempRoot.appendingPathComponent("open.log")
        let tccutilLog = tempRoot.appendingPathComponent("tccutil.log")
        let dest = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let result = try InstallLatestScriptTests().runBash(
            script: installScript,
            arguments: [dest.path],
            environment: [
                "OPEN_LOG": openLog.path,
                "TCCUTIL_LOG": tccutilLog.path,
                "BASH_FUNC_pgrep%%": "() { return 1; }",
                "BASH_FUNC_open%%": "() { printf '%s\\n' \"$1\" > \"$OPEN_LOG\"; }",
                "BASH_FUNC_tccutil%%": "() { printf '%s\\n' \"$*\" >> \"$TCCUTIL_LOG\"; }"
            ]
        )
        #expect(result.status == 0, "Local install failed stderr: \(result.stderr)")
        #expect(result.stdout.contains("Started PinSnap 0.2.0"))
        #expect(!FileManager.default.fileExists(atPath: tccutilLog.path))
        let openedPath = try String(contentsOf: openLog, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(openedPath == dest.appendingPathComponent("PinSnap.app").path)
    }

    @Test("Local install clears the stale Screen Recording TCC entry only when replacing an existing app")
    func localInstallResetsPermissionOnUpgrade() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let scriptsDir = tempRoot.appendingPathComponent("Scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        let installScript = scriptsDir.appendingPathComponent("install.sh")
        try FileManager.default.copyItem(at: repoRoot().appendingPathComponent("Scripts/install.sh"), to: installScript)

        let fakeBuild = scriptsDir.appendingPathComponent("build.sh")
        let fakeBuildBody = """
        set -euo pipefail
        APP_DIR="$DERIVED_DATA_PATH/Build/Products/Release/PinSnap.app/Contents"
        mkdir -p "$APP_DIR/MacOS"
        printf 'fake binary' > "$APP_DIR/MacOS/PinSnap"
        printf '%s' '<plist><dict><key>CFBundleShortVersionString</key>' > "$APP_DIR/Info.plist"
        printf '%s' '<string>0.2.0</string></dict></plist>' >> "$APP_DIR/Info.plist"
        """
        try fakeBuildBody.write(to: fakeBuild, atomically: true, encoding: .utf8)

        let dest = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let existingBinary = dest.appendingPathComponent("PinSnap.app/Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: existingBinary, withIntermediateDirectories: true)
        try Data("old binary".utf8).write(to: existingBinary.appendingPathComponent("PinSnap"))

        let openLog = tempRoot.appendingPathComponent("open.log")
        let tccutilLog = tempRoot.appendingPathComponent("tccutil.log")
        let result = try InstallLatestScriptTests().runBash(
            script: installScript,
            arguments: [dest.path],
            environment: [
                "OPEN_LOG": openLog.path,
                "TCCUTIL_LOG": tccutilLog.path,
                "BASH_FUNC_pgrep%%": "() { return 1; }",
                "BASH_FUNC_open%%": "() { printf '%s\\n' \"$1\" > \"$OPEN_LOG\"; }",
                "BASH_FUNC_tccutil%%": "() { printf '%s\\n' \"$*\" >> \"$TCCUTIL_LOG\"; }"
            ]
        )
        #expect(result.status == 0, "Local install failed stderr: \(result.stderr)")
        let calls = try String(contentsOf: tccutilLog, encoding: .utf8)
        #expect(calls.contains("reset ScreenCapture io.github.solarisbytes.PinSnap"))
    }

    @Test("Local install skips TCC reset when reinstalling the same signed binary")
    func localInstallSkipsResetForSameBinary() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let scriptsDir = tempRoot.appendingPathComponent("Scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        let installScript = scriptsDir.appendingPathComponent("install.sh")
        try FileManager.default.copyItem(at: repoRoot().appendingPathComponent("Scripts/install.sh"), to: installScript)

        let fakeBuild = scriptsDir.appendingPathComponent("build.sh")
        let fakeBuildBody = """
        set -euo pipefail
        APP="$DERIVED_DATA_PATH/Build/Products/Release/PinSnap.app"
        mkdir -p "$APP/Contents/MacOS"
        printf '#!/bin/sh\\nexit 0\\n' > "$APP/Contents/MacOS/PinSnap"
        chmod 755 "$APP/Contents/MacOS/PinSnap"
        cat > "$APP/Contents/Info.plist" <<'PLIST'
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleExecutable</key><string>PinSnap</string>
        <key>CFBundleIdentifier</key><string>io.github.solarisbytes.PinSnap</string>
        <key>CFBundleName</key><string>PinSnap</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleShortVersionString</key><string>0.2.0</string>
        <key>CFBundleVersion</key><string>1</string>
        </dict></plist>
        PLIST
        /usr/bin/codesign --force --deep --sign - "$APP"
        """
        try fakeBuildBody.write(to: fakeBuild, atomically: true, encoding: .utf8)

        let dest = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let tccutilLog = tempRoot.appendingPathComponent("tccutil.log")
        let environment = [
            "TCCUTIL_LOG": tccutilLog.path,
            "BASH_FUNC_pgrep%%": "() { return 1; }",
            "BASH_FUNC_open%%": "() { :; }",
            "BASH_FUNC_tccutil%%": "() { printf '%s\\n' \"$*\" >> \"$TCCUTIL_LOG\"; }"
        ]
        let first = try InstallLatestScriptTests().runBash(
            script: installScript,
            arguments: [dest.path],
            environment: environment
        )
        #expect(first.status == 0, "Fresh local install failed stderr: \(first.stderr)")
        let second = try InstallLatestScriptTests().runBash(
            script: installScript,
            arguments: [dest.path],
            environment: environment
        )
        #expect(second.status == 0, "Same-binary local reinstall failed stderr: \(second.stderr)")
        #expect(!FileManager.default.fileExists(atPath: tccutilLog.path))
    }

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func value(for key: String, in text: String) -> String? {
        for line in text.split(separator: "\n") where line.contains("\(key):") {
            return line.split(separator: ":", maxSplits: 1)[1]
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VersionConsistencyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func writeExecutable(_ data: Data, to url: URL) throws {
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}
