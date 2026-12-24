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
            "notes": "测试发布说明",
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

    @Test("SemVer 优先级遵循官方规则链、v 前缀与构建元数据，拒绝非法格式")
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
            #expect(AppVersion(parsing: invalid) == nil, "不应接受非法版本：\(invalid)")
        }
    }

    @Test("发布清单解析绑定本仓库 releases 前缀并拦截非 HTTPS/陌生域/凭据 URL")
    func manifestValidationBoundaries() throws {
        let valid = try UpdateManifestValidator.decodeAndValidate(data: makeManifestData(), repositorySlug: slug)
        #expect(valid.displayVersion == "0.2.0")
        #expect(valid.sha256 == String(repeating: "ab", count: 32))
        #expect(valid.notes == "测试发布说明")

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

    @Test("手动与自动检查状态转换、间隔节流、开关与重复提醒去重")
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
        // 刚检查成功，间隔内不再自动请求
        #expect(!service.isAutomaticCheckDue())
        await service.checkAutomaticallyIfDue()
        #expect(autoFoundVersions.count == 1)

        // 时间推进一个间隔后再次到期，同一版本不重复弹 toast，但仍保持菜单可用版本状态
        nowBox.value = nowBox.value.addingTimeInterval(3601)
        #expect(service.isAutomaticCheckDue())
        await service.checkAutomaticallyIfDue()
        #expect(autoFoundVersions == ["0.2.0"])
        #expect(service.availableUpdate?.displayVersion == "0.2.0")

        // 手动检查不受自动开关影响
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
            Issue.record("手动检查应返回发现新版本")
        }
        service.stop()

        // 持久化关闭状态能被新实例读取
        let restored = UpdateService(
            defaults: defaults,
            currentVersionProvider: { "0.1.0" },
            automaticChecksAllowed: true
        )
        #expect(!restored.autoCheckEnabled)
    }

    @Test("同版本或旧版本判定为已最新，HTTP 错误返回手动失败且不推进上次成功时间")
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
            Issue.record("同版本应返回已最新")
        }

        // 破坏端点或 HTTP 状态：返回 503，lastCheckDate 不应被本次失败覆盖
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
            Issue.record("503 应返回手动失败结果")
        }
        #expect(!service.isChecking)
    }

    @Test("非正式 Release 渠道默认禁止自动检查但仍可手动检查；测试宿主包默认渠道标记为 NO")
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

    @Test("最低系统版本高于本机时不建议下载并明确提示需升级系统，版本兼容比较正确")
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
        service.onAutomaticUpdateFound = { _ in Issue.record("不兼容系统版本不应触发自动更新通知") }

        await service.checkAutomaticallyIfDue()
        #expect(service.availableUpdate == nil)
        await service.checkForUpdatesManually()
        #expect(service.availableUpdate == nil)
        if case let .requiresNewerSystem(version, minimumSystem) = results.last {
            #expect(version == "0.2.0")
            #expect(minimumSystem == "99.0")
        } else {
            Issue.record("应返回需升级系统结果，实际为 \(String(describing: results.last))")
        }
    }

    @Test("慢滴漏挂起请求受总资源超时约束，超时后可立即恢复后续检查")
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
        #expect(elapsed < 5.0, "挂起请求应在总资源超时内返回，实际耗时 \(elapsed)")
        #expect(!service.isChecking)
        if case .failed = results.last {
            // expected
        } else {
            Issue.record("挂起超时后应返回手动失败结果")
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
        // 永不回调 client，模拟慢滴漏/挂起流，由 URLSession 的 timeoutIntervalForResource 终止。
    }

    override func stopLoading() {}
}
