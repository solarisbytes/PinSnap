import Foundation
import OSLog

enum UpdateCheckResult: Sendable {
    case updateAvailable(ValidatedReleaseUpdate)
    case upToDate(currentVersion: String)
    case requiresNewerSystem(version: String, minimumSystem: String)
    case failed(message: String)
}

enum UpdateFetchError: LocalizedError, Equatable {
    case invalidManifestEndpoint
    case badHTTPStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidManifestEndpoint: "更新检查地址无效"
        case let .badHTTPStatus(code): "检查更新失败（HTTP \(code)）"
        }
    }
}

/// 定期检查 GitHub Releases 更新：拉取固定发布资产 update.json，后台静默发现更新，手动检查回传结果。
@MainActor
final class UpdateService {
    static let defaultRepositorySlug = "solarisbytes/PinSnap"
    static let defaultManifestURLString = "https://github.com/solarisbytes/PinSnap/releases/latest/download/update.json"
    static let defaultCheckInterval: TimeInterval = 6 * 3600

    private enum DefaultsKey {
        static let autoCheckEnabled = "update.autoCheckEnabled"
        static let lastCheckDate = "update.lastCheckDate"
    }

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "Update"
    )
    private let defaults: UserDefaults
    private let now: () -> Date
    private let checkInterval: TimeInterval
    private let currentVersionProvider: () -> String
    private let manifestURLString: String
    private let repositorySlug: String

    private let automaticChecksAllowed: Bool
    private let urlSession: URLSession
    private var periodicTimer: Timer?
    private var lastAutoNotifiedVersion: String?
    var dataLoader: (@MainActor (URLRequest) async throws -> (Data, URLResponse))?

    private(set) var isChecking = false
    private(set) var autoCheckEnabled: Bool
    private(set) var availableUpdate: ValidatedReleaseUpdate?

    var onStateChanged: (() -> Void)?
    var onAutomaticUpdateFound: ((ValidatedReleaseUpdate) -> Void)?
    var onManualResult: ((UpdateCheckResult) -> Void)?

    init(
        defaults: UserDefaults = .standard,
        checkInterval: TimeInterval = UpdateService.defaultCheckInterval,
        manifestURLString: String = UpdateService.defaultManifestURLString,
        repositorySlug: String = UpdateService.defaultRepositorySlug,
        currentVersionProvider: (() -> String)? = nil,
        now: (() -> Date)? = nil,
        automaticChecksAllowed: Bool? = nil,
        session: URLSession? = nil,
        resourceTimeout: TimeInterval = 30
    ) {
        self.defaults = defaults
        self.checkInterval = checkInterval
        self.manifestURLString = manifestURLString
        self.repositorySlug = repositorySlug
        let defaultChannelAllowed = (Bundle.main.object(
            forInfoDictionaryKey: "PinSnapReleaseChannel"
        ) as? String) == "YES"
        self.automaticChecksAllowed = automaticChecksAllowed ?? defaultChannelAllowed
        if let session {
            urlSession = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = resourceTimeout
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
            urlSession = URLSession(configuration: configuration)
        }
        self.now = now ?? { Date() }
        self.currentVersionProvider = currentVersionProvider ?? {
            (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
        }
        if defaults.object(forKey: DefaultsKey.autoCheckEnabled) != nil {
            autoCheckEnabled = defaults.bool(forKey: DefaultsKey.autoCheckEnabled)
        } else {
            autoCheckEnabled = true
        }
    }

    func start() {
        guard periodicTimer == nil else { return }
        periodicTimer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkAutomaticallyIfDue()
            }
        }
        Task { [weak self] in
            await self?.checkAutomaticallyIfDue()
        }
    }

    func stop() {
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        autoCheckEnabled = enabled
        defaults.set(enabled, forKey: DefaultsKey.autoCheckEnabled)
        onStateChanged?()
        if enabled {
            Task { [weak self] in
                await self?.checkAutomaticallyIfDue()
            }
        }
    }

    /// 纯调度判断：是否开启自动检查且距上次成功检查已超过间隔（测试不依赖真实等待）。
    func isAutomaticCheckDue() -> Bool {
        guard automaticChecksAllowed, autoCheckEnabled else { return false }
        let lastTimestamp = defaults.object(forKey: DefaultsKey.lastCheckDate) as? TimeInterval
        guard let lastTimestamp else { return true }
        return now().timeIntervalSince1970 - lastTimestamp >= checkInterval
    }

    func checkAutomaticallyIfDue() async {
        guard isAutomaticCheckDue() else { return }
        await performCheck(manual: false)
    }

    func checkForUpdatesManually() async {
        await performCheck(manual: true)
    }

    private func performCheck(manual: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        onStateChanged?()
        defer {
            isChecking = false
            onStateChanged?()
        }

        do {
            let latest = try await fetchAndValidateLatest()
            let rawCurrentVersion = currentVersionProvider()
            guard let currentVersion = AppVersion(parsing: rawCurrentVersion) else {
                throw UpdateValidationError.invalidVersion(rawCurrentVersion)
            }
            defaults.set(now().timeIntervalSince1970, forKey: DefaultsKey.lastCheckDate)
            handleValidatedUpdate(latest, currentVersion: currentVersion, manual: manual)
        } catch {
            logger.error("更新检查失败: \(error.localizedDescription, privacy: .public)")
            if manual {
                onManualResult?(.failed(message: error.localizedDescription))
            }
        }
    }

    private func fetchAndValidateLatest() async throws -> ValidatedReleaseUpdate {
        guard let endpoint = URL(string: manifestURLString), endpoint.scheme?.lowercased() == "https" else {
            throw UpdateFetchError.invalidManifestEndpoint
        }
        let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let data: Data
        let response: URLResponse
        if let dataLoader {
            (data, response) = try await dataLoader(request)
        } else {
            (data, response) = try await urlSession.data(for: request)
        }
        if let httpResponse = response as? HTTPURLResponse, !(200 ..< 300).contains(httpResponse.statusCode) {
            throw UpdateFetchError.badHTTPStatus(httpResponse.statusCode)
        }
        return try UpdateManifestValidator.decodeAndValidate(data: data, repositorySlug: repositorySlug)
    }

    private func handleValidatedUpdate(_ latest: ValidatedReleaseUpdate, currentVersion: AppVersion, manual: Bool) {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        guard latest.isSystemCompatible(osVersion) else {
            availableUpdate = nil
            if manual {
                onManualResult?(
                    .requiresNewerSystem(
                        version: latest.displayVersion,
                        minimumSystem: latest.minimumSystemVersion ?? ""
                    )
                )
            }
            return
        }

        let hasUpdate = latest.version > currentVersion
        availableUpdate = hasUpdate ? latest : nil
        if manual {
            onManualResult?(hasUpdate ? .updateAvailable(latest) : .upToDate(currentVersion: currentVersion.coreString))
        } else if hasUpdate, lastAutoNotifiedVersion != latest.displayVersion {
            lastAutoNotifiedVersion = latest.displayVersion
            onAutomaticUpdateFound?(latest)
        }
    }
}
