import Foundation
@testable import PinSnap
import Testing

@MainActor
struct UpdateServiceTests {
    private let slug = "solarisbytes/PinSnap"

    private func makeManifestData(
        version: String = "0.2.0",
        downloadURL: String? = nil,
        releaseNotesURL: String? = nil,
        sha256: String? = String(repeating: "AB", count: 32),
        minimumSystemVersion: String? = nil
    ) throws -> Data {
        let tag = "v\(version)"
        var payload: [String: Any] = [
            "version": version,
            "tag": tag,
            "downloadURL": downloadURL ??
                "https://github.com/solarisbytes/PinSnap/releases/download/\(tag)/PinSnap-\(version).zip",
            "releaseNotesURL": releaseNotesURL ?? "https://github.com/solarisbytes/PinSnap/releases/tag/\(tag)",
            "notes": "Test release notes",
            "sha256": sha256 ?? ""
        ]
        if let minimumSystemVersion {
            payload["minimumSystemVersion"] = minimumSystemVersion
        }
        return try JSONSerialization.data(withJSONObject: payload)
    }

    private func makeHTTPResponse(status: Int = 200) throws -> HTTPURLResponse {
        let url =
            try #require(URL(string: "https://github.com/solarisbytes/PinSnap/releases/latest/download/update.json"))
        return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
    }

    private func makeDefaults() throws -> (defaults: UserDefaults, cleanup: () -> Void) {
        let suite = "PinSnapTests.Update.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    @Test("SemVer precedence follows the official rule chain, v prefix and build metadata, and rejects invalid formats")
    func semanticVersionOrderingAndValidation() throws {
        let chain = [
            "1.0.0-alpha",
            "1.0.0-alpha.1",
            "1.0.0-alpha.beta",
            "1.0.0-beta",
            "1.0.0-beta.2",
            "1.0.0-beta.11",
            "1.0.0-rc.1",
            "1.0.0"
        ]
        let versions = try chain.map { raw in try #require(AppVersion(parsing: raw)) }
        for index in 0 ..< (versions.count - 1) {
            #expect(versions[index] < versions[index + 1])
            #expect(!(versions[index + 1] < versions[index]))
        }
        let ten = try #require(AppVersion(parsing: "0.10.0"))
        let nine = try #require(AppVersion(parsing: "0.9.9"))
        #expect(ten > nine)
        let prefixed = try #require(AppVersion(parsing: "v0.2.0+build.5"))
        let plain = try #require(AppVersion(parsing: "0.2.0"))
        #expect(!(prefixed < plain) && !(plain < prefixed))

        for invalid in ["", "v", "1.2", "1.2.3.4", "1.2.x", "1.2.3-", "1.2.3+", "-1.2.3", "1.2.3-a..b"] {
            #expect(AppVersion(parsing: invalid) == nil, "Invalid version should not be accepted: \(invalid)")
        }
    }

    @Test(
        "Release manifest parsing binds repo releases prefix and blocks non-HTTPS, unknown-domain, or credential URLs"
    )
    func manifestValidationBoundaries() throws {
        let valid = try UpdateManifestValidator.decodeAndValidate(data: makeManifestData(), repositorySlug: slug)
        #expect(valid.displayVersion == "0.2.0")
        #expect(valid.sha256 == String(repeating: "ab", count: 32))
        #expect(valid.notes == "Test release notes")

        let localSlug = slug
        let badURLs = [
            "http://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/a.zip",
            "https://evil.example.com/solarisbytes/PinSnap/releases/download/v0.2.0/a.zip",
            "https://github.com/other/repo/releases/download/v0.2.0/a.zip",
            "https://user:pw@github.com/solarisbytes/PinSnap/releases/download/v0.2.0/a.zip"
        ]
        for badURL in badURLs {
            let data = try makeManifestData(downloadURL: badURL)
            #expect(throws: UpdateValidationError.self) {
                try UpdateManifestValidator.decodeAndValidate(data: data, repositorySlug: localSlug)
            }
        }

        #expect(throws: UpdateValidationError.self) {
            try UpdateManifestValidator.decodeAndValidate(data: Data("not-json".utf8), repositorySlug: slug)
        }
        #expect(throws: UpdateValidationError.self) {
            try UpdateManifestValidator.decodeAndValidate(
                data: makeManifestData(version: "bad-version"),
                repositorySlug: slug
            )
        }
        #expect(throws: UpdateValidationError.self) {
            try UpdateManifestValidator.decodeAndValidate(
                data: makeManifestData(sha256: "1234"),
                repositorySlug: slug
            )
        }
    }

    @Test(
        "Manual and automatic check transitions, interval throttling, toggles, and duplicate reminder dedup"
    )
    func serviceChecksAndIntervalPolicy() async throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let nowBox = NowBox(value: Date(timeIntervalSince1970: 1_700_000_000))
        let service = UpdateService(
            defaults: defaults,
            checkInterval: 3600,
            currentVersionProvider: { "0.1.0" },
            now: { nowBox.value },
            automaticChecksAllowed: true
        )
        let data = try makeManifestData(version: "0.2.0")
        let response = try makeHTTPResponse(status: 200)
        service.dataLoader = { _ in (data, response) }

        var manualResults: [UpdateCheckResult] = []
        var autoFoundVersions: [String] = []
        service.onManualResult = { manualResults.append($0) }
        service.onAutomaticUpdateFound = { autoFoundVersions.append($0.displayVersion) }

        #expect(service.isAutomaticCheckDue())
        await service.checkAutomaticallyIfDue()
        #expect(autoFoundVersions == ["0.2.0"])
        #expect(!service.isChecking)
        #expect(service.availableUpdate?.displayVersion == "0.2.0")
        // After a successful check, no automatic request within the interval
        #expect(!service.isAutomaticCheckDue())
        await service.checkAutomaticallyIfDue()
        #expect(autoFoundVersions.count == 1)

        // After advancing one interval it is due again; the same version does not show another toast but remains
        // available in the menu
        nowBox.value = nowBox.value.addingTimeInterval(3601)
        #expect(service.isAutomaticCheckDue())
        await service.checkAutomaticallyIfDue()
        #expect(autoFoundVersions == ["0.2.0"])
        #expect(service.availableUpdate?.displayVersion == "0.2.0")

        // Manual checks are not affected by the auto-check toggle
        service.setAutoCheckEnabled(false)
        #expect(!service.autoCheckEnabled)
        nowBox.value = nowBox.value.addingTimeInterval(7200)
        await service.checkAutomaticallyIfDue()
        #expect(manualResults.isEmpty)

        await service.checkForUpdatesManually()
        #expect(manualResults.count == 1)
        if case let .updateAvailable(update) = manualResults.first {
            #expect(update.displayVersion == "0.2.0")
        } else {
            Issue.record("Manual check should report an available update")
        }
        service.stop()

        // Persisted disabled state can be read by a new instance
        let restored = UpdateService(
            defaults: defaults,
            currentVersionProvider: { "0.1.0" },
            automaticChecksAllowed: true
        )
        #expect(!restored.autoCheckEnabled)
    }

    @Test(
        "Same or older version is up to date; HTTP errors fail manually without advancing last-success time"
    )
    func upToDateAndHTTPErrorHandling() async throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let service = UpdateService(
            defaults: defaults,
            checkInterval: 3600,
            currentVersionProvider: { "0.2.0" }
        )
        let equalData = try makeManifestData(version: "0.2.0")
        let okResponse = try makeHTTPResponse(status: 200)
        service.dataLoader = { _ in (equalData, okResponse) }

        var results: [UpdateCheckResult] = []
        service.onManualResult = { results.append($0) }
        await service.checkForUpdatesManually()
        #expect(service.availableUpdate == nil)
        if case .upToDate = results.first {
            // expected
        } else {
            Issue.record("Same version should return up to date")
        }

        // Break endpoint or HTTP status: returns 503 and lastCheckDate must not be overwritten by this failure
        let previousTimestamp = defaults.object(forKey: "update.lastCheckDate") as? TimeInterval
        let errorResponse = try makeHTTPResponse(status: 503)
        service.dataLoader = { _ in (equalData, errorResponse) }
        results.removeAll()
        await service.checkForUpdatesManually()
        let afterErrorTimestamp = defaults.object(forKey: "update.lastCheckDate") as? TimeInterval
        #expect(afterErrorTimestamp == previousTimestamp)
        if case .failed = results.first {
            // expected
        } else {
            Issue.record("503 should return a manual failure result")
        }
        #expect(!service.isChecking)
    }

    @Test(
        "Non-release channels disable auto-check by default but allow manual checks; test host channel flag is NO"
    )
    func releaseChannelGatesAutomaticChecksOnly() async throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        #expect((Bundle.main.object(forInfoDictionaryKey: "PinSnapReleaseChannel") as? String) == "NO")

        let service = UpdateService(
            defaults: defaults,
            checkInterval: 3600,
            currentVersionProvider: { "0.1.0" },
            automaticChecksAllowed: false
        )
        let data = try makeManifestData(version: "0.2.0")
        let response = try makeHTTPResponse(status: 200)
        var loaderCalls = 0
        service.dataLoader = { _ in
            loaderCalls += 1
            return (data, response)
        }
        var manualCount = 0
        service.onManualResult = { _ in manualCount += 1 }

        #expect(!service.isAutomaticCheckDue())
        await service.checkAutomaticallyIfDue()
        #expect(loaderCalls == 0)

        await service.checkForUpdatesManually()
        #expect(loaderCalls == 1)
        #expect(manualCount == 1)
    }

    @Test(
        "Minimum OS above this machine avoids recommending download and reports required OS upgrade"
    )
    func minimumSystemVersionGuard() async throws {
        let current = OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 0)
        #expect(ValidatedReleaseUpdate.isSystemVersion(current, atLeastMinimum: nil))
        #expect(ValidatedReleaseUpdate.isSystemVersion(current, atLeastMinimum: "14.0"))
        #expect(ValidatedReleaseUpdate.isSystemVersion(current, atLeastMinimum: "14.2"))
        #expect(!ValidatedReleaseUpdate.isSystemVersion(current, atLeastMinimum: "14.3"))
        #expect(!ValidatedReleaseUpdate.isSystemVersion(current, atLeastMinimum: "15.0"))

        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let service = UpdateService(
            defaults: defaults,
            currentVersionProvider: { "0.1.0" },
            automaticChecksAllowed: true
        )
        let data = try makeManifestData(version: "0.2.0", minimumSystemVersion: "99.0")
        let response = try makeHTTPResponse(status: 200)
        service.dataLoader = { _ in (data, response) }
        var results: [UpdateCheckResult] = []
        service.onManualResult = { results.append($0) }
        service
            .onAutomaticUpdateFound = { _ in
                Issue.record("An incompatible OS version should not trigger an automatic update notice")
            }

        await service.checkAutomaticallyIfDue()
        #expect(service.availableUpdate == nil)
        await service.checkForUpdatesManually()
        #expect(service.availableUpdate == nil)
        if case let .requiresNewerSystem(version, minimumSystem) = results.last {
            #expect(version == "0.2.0")
            #expect(minimumSystem == "99.0")
        } else {
            Issue.record("Should return requires-newer-OS result; actual: \(String(describing: results.last))")
        }
    }

    @Test(
        "Slow-drip suspended requests respect resource timeout and resume later checks immediately"
    )
    func hungRequestResourceTimeoutRecovers() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HangingURLProtocol.self]
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 0.5
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let service = UpdateService(
            defaults: defaults,
            currentVersionProvider: { "0.1.0" },
            session: session,
            resourceTimeout: 0.5
        )
        var results: [UpdateCheckResult] = []
        service.onManualResult = { results.append($0) }

        let start = Date()
        await service.checkForUpdatesManually()
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 5.0, "Suspended request should return within the resource timeout; actual elapsed \(elapsed)")
        #expect(!service.isChecking)
        if case .failed = results.last {
            // expected
        } else {
            Issue.record("After suspended timeout it should return a manual failure result")
        }

        let data = try makeManifestData(version: "0.2.0")
        let response = try makeHTTPResponse(status: 200)
        service.dataLoader = { _ in (data, response) }
        await service.checkForUpdatesManually()
        #expect(service.availableUpdate?.displayVersion == "0.2.0")
        #expect(!service.isChecking)
    }

    @MainActor
    private final class NowBox {
        var value: Date

        init(value: Date) { self.value = value }
    }
}

private final class HangingURLProtocol: URLProtocol {
    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // Never call back the client, simulating a slow-drip/suspended stream terminated by URLSession's
        // timeoutIntervalForResource.
    }

    override func stopLoading() {}
}
