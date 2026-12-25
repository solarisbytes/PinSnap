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
    case invalidResponse
    case manifestTooLarge
    case badHTTPStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidManifestEndpoint: L10n.tr("update.error.invalidEndpoint")
        case .invalidResponse: L10n.tr("update.error.invalidResponse")
        case .manifestTooLarge: L10n.tr("update.error.manifestTooLarge")
        case let .badHTTPStatus(code): L10n.format("update.error.badHTTPStatusCheck", code)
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
    private let ownsURLSession: Bool
    private let urlSession: URLSession
    private var periodicTimer: Timer?
    private var scheduledCheckTask: Task<Void, Never>?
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
            ownsURLSession = false
            urlSession = session
        } else {
            ownsURLSession = true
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
        // 采用不超过 15 分钟的轮询节拍配合 isAutomaticCheckDue()，避免网络耗时 Δ 导致 6h 整点 tick 隔次跳过。
        let pollInterval = max(1, min(checkInterval, 15 * 60))
        periodicTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.launchAutomaticCheck()
            }
        }
        launchAutomaticCheck()
    }

    func stop() {
        periodicTimer?.invalidate()
        periodicTimer = nil
        scheduledCheckTask?.cancel()
        scheduledCheckTask = nil
        if ownsURLSession {
            urlSession.invalidateAndCancel()
        }
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        autoCheckEnabled = enabled
        defaults.set(enabled, forKey: DefaultsKey.autoCheckEnabled)
        onStateChanged?()
        if enabled {
            launchAutomaticCheck()
        }
    }

    private func launchAutomaticCheck() {
        scheduledCheckTask?.cancel()
        scheduledCheckTask = Task { [weak self] in
            await self?.checkAutomaticallyIfDue()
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
            guard !Task.isCancelled else { return }
            let rawCurrentVersion = currentVersionProvider()
            guard let currentVersion = AppVersion(parsing: rawCurrentVersion) else {
                throw UpdateValidationError.invalidVersion(rawCurrentVersion)
            }
            defaults.set(now().timeIntervalSince1970, forKey: DefaultsKey.lastCheckDate)
            handleValidatedUpdate(latest, currentVersion: currentVersion, manual: manual)
        } catch is CancellationError {
            return
        } catch {
            logger.error("Update check failed: \(error.localizedDescription, privacy: .private)")
            if manual {
                onManualResult?(.failed(message: userFacingErrorMessage(for: error)))
            }
        }
    }

    private func userFacingErrorMessage(for error: Error) -> String {
        if let fetchError = error as? UpdateFetchError, let message = fetchError.errorDescription {
            return message
        }
        if let validationError = error as? UpdateValidationError, let message = validationError.errorDescription {
            return message
        }
        return L10n.tr("update.error.checkFailed")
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
            (data, response) = try await loadBoundedData(for: request)
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateFetchError.invalidResponse
        }
        if let finalScheme = httpResponse.url?.scheme?.lowercased(), finalScheme != "https" {
            throw UpdateFetchError.invalidManifestEndpoint
        }
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw UpdateFetchError.badHTTPStatus(httpResponse.statusCode)
        }
        guard data.count <= UpdateManifestValidator.maxManifestByteCount else {
            throw UpdateFetchError.manifestTooLarge
        }
        return try UpdateManifestValidator.decodeAndValidate(data: data, repositorySlug: repositorySlug)
    }

    private func loadBoundedData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await urlSession.bytes(for: request)
        let limit = UpdateManifestValidator.maxManifestByteCount
        if response.expectedContentLength > Int64(limit) {
            throw UpdateFetchError.manifestTooLarge
        }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), limit))
        }
        for try await byte in bytes {
            if data.count >= limit {
                throw UpdateFetchError.manifestTooLarge
            }
            data.append(byte)
        }
        return (data, response)
    }

    private func handleValidatedUpdate(_ latest: ValidatedReleaseUpdate, currentVersion: AppVersion, manual: Bool) {
        let hasUpdate = latest.version > currentVersion
        guard hasUpdate else {
            availableUpdate = nil
            if manual {
                onManualResult?(.upToDate(currentVersion: currentVersion.coreString))
            }
            return
        }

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

        availableUpdate = latest
        if manual {
            onManualResult?(.updateAvailable(latest))
        } else if lastAutoNotifiedVersion != latest.displayVersion {
            lastAutoNotifiedVersion = latest.displayVersion
            onAutomaticUpdateFound?(latest)
        }
    }
}
