import AppKit
import Foundation

@MainActor
protocol UpdateInstallDriving: AnyObject {
    func downloadAndExtract(
        update: ValidatedReleaseUpdate,
        workDirectory: URL,
        onProgress: @escaping @MainActor (UpdateInstallProgress) -> Void
    ) async throws -> URL

    func prepareReplacement(
        update: ValidatedReleaseUpdate,
        extractedAppURL: URL,
        targetAppURL: URL,
        installationDirectory: URL
    ) async throws -> StagedAppUpdate

    func commitPreparedReplacement(_ staged: StagedAppUpdate) async throws
    func rollbackInstallation(_ staged: StagedAppUpdate) async throws
    func finishInstallation(_ staged: StagedAppUpdate) async

    /// Fire-and-forget launch attempt used to make Gatekeeper register a block so System Settings shows "Open Anyway".
    func attemptQuarantinedLaunch(at url: URL)

    /// Opens the replacement and returns `true` only once a new, still-running instance has been observed.
    func openNewApplication(at url: URL) async -> Bool
}

struct RunningInstanceCandidate {
    let processIdentifier: pid_t
    let bundleURL: URL?
    let isTerminated: Bool
}

enum NewInstanceLaunchVerifier {
    static func containsNewInstance(
        candidates: [RunningInstanceCandidate],
        excludedPIDs: Set<pid_t>,
        targetURL: URL
    ) -> Bool {
        let targetPath = targetURL.standardizedFileURL.path
        return candidates.contains { candidate in
            !excludedPIDs.contains(candidate.processIdentifier)
                && !candidate.isTerminated
                && candidate.bundleURL?.standardizedFileURL.path == targetPath
        }
    }
}

@MainActor
final class LiveUpdateInstallDriver: UpdateInstallDriving {
    private static let bundleIdentifier = "io.github.solarisbytes.PinSnap"
    private static let launchVerificationTimeout: Duration = .seconds(15)
    private static let pollInterval: Duration = .milliseconds(200)
    private static let stabilityDuration: Duration = .seconds(1)

    private let installer = UpdateInstaller()

    func downloadAndExtract(
        update: ValidatedReleaseUpdate,
        workDirectory: URL,
        onProgress: @escaping @MainActor (UpdateInstallProgress) -> Void
    ) async throws -> URL {
        try await installer.downloadAndExtract(update: update, workDirectory: workDirectory, onProgress: onProgress)
    }

    func prepareReplacement(
        update: ValidatedReleaseUpdate,
        extractedAppURL: URL,
        targetAppURL: URL,
        installationDirectory: URL
    ) async throws -> StagedAppUpdate {
        let installer = installer
        return try await Task.detached(priority: .userInitiated) {
            try installer.prepareReplacement(
                extractedAppURL: extractedAppURL,
                targetAppURL: targetAppURL,
                installationDirectory: installationDirectory,
                expectedVersion: update.version
            )
        }.value
    }

    func commitPreparedReplacement(_ staged: StagedAppUpdate) async throws {
        let installer = installer
        try await Task.detached(priority: .userInitiated) {
            try installer.commitPreparedReplacement(staged)
        }.value
    }

    func rollbackInstallation(_ staged: StagedAppUpdate) async throws {
        let installer = installer
        try await Task.detached(priority: .userInitiated) {
            try installer.rollbackInstallation(staged)
        }.value
    }

    func finishInstallation(_ staged: StagedAppUpdate) async {
        let installer = installer
        _ = await Task.detached(priority: .utility) {
            installer.finishInstallation(staged)
        }.value
    }

    func attemptQuarantinedLaunch(at url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: Self.newInstanceOpenConfiguration()) { _, _ in }
    }

    func openNewApplication(at url: URL) async -> Bool {
        let configuration = Self.newInstanceOpenConfiguration()
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let excludedPIDs = Set(Self.runningCandidates().map(\.processIdentifier)).union([currentPID])
        let accepted = await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
        guard accepted, !Task.isCancelled else { return false }
        return await waitForVerifiedNewInstance(at: url, excludedPIDs: excludedPIDs)
    }

    private func waitForVerifiedNewInstance(at url: URL, excludedPIDs: Set<pid_t>) async -> Bool {
        let deadline = ContinuousClock.now + Self.launchVerificationTimeout
        while ContinuousClock.now < deadline {
            if Task.isCancelled { return false }
            if Self.hasRunningNewInstance(at: url, excludedPIDs: excludedPIDs) {
                return await confirmInstanceStability(at: url, excludedPIDs: excludedPIDs, deadline: deadline)
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
        return false
    }

    private func confirmInstanceStability(
        at url: URL,
        excludedPIDs: Set<pid_t>,
        deadline: ContinuousClock.Instant
    ) async -> Bool {
        let stableUntil = min(ContinuousClock.now + Self.stabilityDuration, deadline)
        while ContinuousClock.now < stableUntil {
            if Task.isCancelled { return false }
            try? await Task.sleep(for: Self.pollInterval)
            guard Self.hasRunningNewInstance(at: url, excludedPIDs: excludedPIDs) else { return false }
        }
        return Self.hasRunningNewInstance(at: url, excludedPIDs: excludedPIDs)
    }

    private static func newInstanceOpenConfiguration() -> NSWorkspace.OpenConfiguration {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        return configuration
    }

    private static func runningCandidates() -> [RunningInstanceCandidate] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).map {
            RunningInstanceCandidate(
                processIdentifier: $0.processIdentifier,
                bundleURL: $0.bundleURL,
                isTerminated: $0.isTerminated
            )
        }
    }

    private static func hasRunningNewInstance(at url: URL, excludedPIDs: Set<pid_t>) -> Bool {
        NewInstanceLaunchVerifier.containsNewInstance(
            candidates: runningCandidates(),
            excludedPIDs: excludedPIDs,
            targetURL: url
        )
    }
}
