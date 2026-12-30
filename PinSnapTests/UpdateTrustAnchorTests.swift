import Foundation
import os
@testable import PinSnap
import Testing

@MainActor
struct UpdateTrustAnchorTests {
    @Test("Untrusted download URLs and malformed hashes are rejected before any download starts")
    func trustAnchorRejectionsBeforeDownload() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("UpdateTrustAnchorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let updateURL = try #require(URL(
            string: "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap-0.2.0.zip"
        ))
        let notesURL = try #require(URL(string: "https://github.com/solarisbytes/PinSnap/releases/tag/v0.2.0"))
        let version = try #require(AppVersion(parsing: "0.2.0"))
        let downloadCalls = OSAllocatedUnfairLock(initialState: 0)
        let installer = UpdateInstaller(downloadHandler: { _, _, _ in
            downloadCalls.withLock { $0 += 1 }
            throw UpdateInstallError.invalidDownloadResponse
        })
        let invalidURLUpdate = try makeUpdate(
            downloadURL: #require(
                URL(string: "http://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/a.zip")
            ),
            releaseNotesURL: notesURL,
            version: version,
            sha256: String(repeating: "ab", count: 32)
        )
        await expectError(.invalidDownloadURL) {
            _ = try await installer.downloadAndExtract(
                update: invalidURLUpdate,
                workDirectory: root.appendingPathComponent("InvalidURL")
            )
        }

        let malformedSHAUpdate = makeUpdate(
            downloadURL: updateURL,
            releaseNotesURL: notesURL,
            version: version,
            sha256: "not-a-sha256"
        )
        await expectError(.missingSHA256) {
            _ = try await installer.downloadAndExtract(
                update: malformedSHAUpdate,
                workDirectory: root.appendingPathComponent("MalformedSHA")
            )
        }
        #expect(downloadCalls.withLock { $0 } == 0)
    }

    private func makeUpdate(
        downloadURL: URL,
        releaseNotesURL: URL,
        version: AppVersion,
        sha256: String
    ) -> ValidatedReleaseUpdate {
        ValidatedReleaseUpdate(
            version: version,
            displayVersion: "0.2.0",
            tag: nil,
            downloadURL: downloadURL,
            releaseNotesURL: releaseNotesURL,
            notes: "",
            sha256: sha256,
            minimumSystemVersion: nil
        )
    }

    private func expectError(
        _ expected: UpdateInstallError,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Expected to throw \(expected), but the operation succeeded")
        } catch let error as UpdateInstallError {
            #expect(error == expected)
        } catch {
            Issue.record("Threw an unexpected error: \(error)")
        }
    }
}
