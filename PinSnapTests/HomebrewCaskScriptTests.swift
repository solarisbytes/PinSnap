import Foundation
@testable import PinSnap
import Testing

@MainActor
struct HomebrewCaskScriptTests {
    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func runCaskScript(manifestURL: URL, caskURL: URL) throws -> (status: Int32, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "bash",
            repoRoot().appendingPathComponent("Scripts/update-homebrew-cask.sh").path,
            manifestURL.path,
            caskURL.path
        ]
        let errPipe = Pipe()
        process.standardOutput = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (process.terminationStatus, stderr)
    }

    @Test("Cask rejects missing downloadURL and generated upgrade postflight resets Screen Recording permission")
    func caskRejectsInvalidManifestAndResetsPermissionOnUpgrade() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapCaskTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manifestURL = tempDir.appendingPathComponent("update.json")
        let caskURL = tempDir.appendingPathComponent("pinsnap.rb")
        let invalidManifest: [String: Any] = [
            "version": "0.2.0",
            "sha256": String(repeating: "a", count: 64),
            "minimumSystemVersion": "14.0"
        ]
        try JSONSerialization.data(withJSONObject: invalidManifest).write(to: manifestURL)
        let invalidResult = try runCaskScript(manifestURL: manifestURL, caskURL: caskURL)
        #expect(invalidResult.status != 0)

        let validManifest: [String: Any] = [
            "version": "0.2.0",
            "sha256": String(repeating: "a", count: 64),
            "minimumSystemVersion": "14.0",
            "downloadURL": "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap-0.2.0.zip"
        ]
        try JSONSerialization.data(withJSONObject: validManifest).write(to: manifestURL)
        let validResult = try runCaskScript(manifestURL: manifestURL, caskURL: caskURL)
        #expect(validResult.status == 0, "Cask generation failed stderr: \(validResult.stderr)")
        let cask = try String(contentsOf: caskURL, encoding: .utf8)
        #expect(cask.contains("preflight"))
        #expect(cask.contains("postflight"))
        #expect(cask.contains("tccutil"))
        #expect(cask.contains("reset"))
        #expect(cask.contains("ScreenCapture"))
        #expect(cask.contains("must_succeed: false"))
        #expect(cask.contains("Screen Recording permission"))
        #expect(cask.contains("If it still fails"))

        let ruby = Process()
        ruby.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        ruby.arguments = ["-c", caskURL.path]
        ruby.standardOutput = Pipe()
        ruby.standardError = Pipe()
        try ruby.run()
        ruby.waitUntilExit()
        #expect(ruby.terminationStatus == 0)
    }
}
