import Foundation
@testable import PinSnap
import Testing

@MainActor
struct InstallLatestScriptPermissionTests {
    @Test("Upgrade clears the stale Screen Recording TCC entry; fresh install does not")
    func upgradeResetsScreenCapturePermission() throws {
        let runner = InstallLatestScriptTests()
        let root = try runner.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try runner.makeFakeAppZip(in: root, version: "0.3.3", marker: "upgraded")
        let log = root.appendingPathComponent("tccutil.log")
        let environment = [
            "PINSNAP_NO_RESTART": "1",
            "PINSNAP_DOWNLOAD_URL": zip.absoluteString,
            "TCCUTIL_LOG": log.path,
            "BASH_FUNC_tccutil%%": "() { printf '%s\\n' \"$*\" >> \"$TCCUTIL_LOG\"; }"
        ]

        let upgradeDest = root.appendingPathComponent("upgrade-dest", isDirectory: true)
        try runner.installOriginalDummyApp(in: upgradeDest)
        let upgrade = try runner.runBash(arguments: [upgradeDest.path], environment: environment)
        #expect(upgrade.status == 0, "Upgrade failed stderr: \(upgrade.stderr)")
        let calls = try String(contentsOf: log, encoding: .utf8)
        #expect(calls.contains("reset ScreenCapture io.github.solarisbytes.PinSnap"))

        try FileManager.default.removeItem(at: log)
        let freshDest = root.appendingPathComponent("fresh-dest", isDirectory: true)
        let fresh = try runner.runBash(arguments: [freshDest.path], environment: environment)
        #expect(fresh.status == 0, "Fresh install failed stderr: \(fresh.stderr)")
        #expect(!FileManager.default.fileExists(atPath: log.path))

        let reinstall = try runner.runBash(arguments: [freshDest.path], environment: environment)
        #expect(reinstall.status == 0, "Same-binary reinstall failed stderr: \(reinstall.stderr)")
        #expect(!FileManager.default.fileExists(atPath: log.path))
    }

    @Test("Upgrade succeeds even when tccutil reset fails")
    func upgradeSurvivesTccutilFailure() throws {
        let runner = InstallLatestScriptTests()
        let root = try runner.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = try runner.makeFakeAppZip(in: root, version: "0.3.4", marker: "upgraded")
        let dest = root.appendingPathComponent("upgrade-dest", isDirectory: true)
        try runner.installOriginalDummyApp(in: dest)

        let result = try runner.runBash(
            arguments: [dest.path],
            environment: [
                "PINSNAP_NO_RESTART": "1",
                "PINSNAP_DOWNLOAD_URL": zip.absoluteString,
                "BASH_FUNC_tccutil%%": "() { return 1; }"
            ]
        )
        #expect(result.status == 0, "Upgrade failed stderr: \(result.stderr)")
        let marker = dest.appendingPathComponent("PinSnap.app/Contents/marker.txt")
        #expect(try String(contentsOf: marker) == "upgraded")
    }
}
