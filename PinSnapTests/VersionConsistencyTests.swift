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
        let dest = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let result = try InstallLatestScriptTests().runBash(
            script: installScript,
            arguments: [dest.path],
            environment: [
                "OPEN_LOG": openLog.path,
                "BASH_FUNC_pgrep%%": "() { return 1; }",
                "BASH_FUNC_open%%": "() { printf '%s\\n' \"$1\" > \"$OPEN_LOG\"; }"
            ]
        )
        #expect(result.status == 0, "Local install failed stderr: \(result.stderr)")
        #expect(result.stdout.contains("Started PinSnap 0.2.0"))
        let openedPath = try String(contentsOf: openLog, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(openedPath == dest.appendingPathComponent("PinSnap.app").path)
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
