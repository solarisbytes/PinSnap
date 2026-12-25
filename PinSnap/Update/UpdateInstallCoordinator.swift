import AppKit
import Foundation

enum UpdateInstallCoordinatorState: Equatable {
    case idle
    case installing(UUID)
    case cancelling(UUID)
    case restarting(UUID)
    case rollingBack(UUID)

    var sessionID: UUID? {
        switch self {
        case .idle: nil
        case let .installing(id), let .cancelling(id), let .restarting(id), let .rollingBack(id): id
        }
    }

    var isBusy: Bool { self != .idle }
}

struct UpdateInstallStatus: Equatable {
    let message: String
    let downloadProgress: UpdateDownloadProgress?

    init(message: String, downloadProgress: UpdateDownloadProgress? = nil) {
        self.message = message
        self.downloadProgress = downloadProgress
    }
}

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
    func openNewApplication(at url: URL) async -> Bool
}

@MainActor
private final class LiveUpdateInstallDriver: UpdateInstallDriving {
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

    func openNewApplication(at url: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
    }
}

/// Single active install session state machine: after cancellation, waits for the old task to fully clean up before
/// returning to idle so old-task teardown cannot clear a new task.
@MainActor
final class UpdateInstallCoordinator {
    private let driver: any UpdateInstallDriving
    private let accessProvider: any DirectoryAccessProviding
    private let terminateApplication: @MainActor () -> Void
    private let targetAppURLProvider: @MainActor () -> URL
    private var activeTask: Task<Void, Never>?
    private var activeUpdate: ValidatedReleaseUpdate?
    private var restorePromptOnCancellation = true
    private var acceptsDownloadProgress = false

    private(set) var state: UpdateInstallCoordinatorState = .idle
    var onStateChanged: (() -> Void)?
    var onStatus: ((ValidatedReleaseUpdate, UpdateInstallStatus, Bool) -> Void)?
    var onRestarting: ((ValidatedReleaseUpdate) -> Void)?
    var onFailure: ((ValidatedReleaseUpdate, String) -> Void)?
    var onCancelled: ((ValidatedReleaseUpdate, Bool) -> Void)?

    var isBusy: Bool { state.isBusy }

    init(
        driver: any UpdateInstallDriving = LiveUpdateInstallDriver(),
        accessProvider: any DirectoryAccessProviding = InstallationAccessProvider(),
        targetAppURLProvider: @escaping @MainActor () -> URL = { Bundle.main.bundleURL },
        terminateApplication: @escaping @MainActor () -> Void
    ) {
        self.driver = driver
        self.accessProvider = accessProvider
        self.targetAppURLProvider = targetAppURLProvider
        self.terminateApplication = terminateApplication
    }

    @discardableResult
    func start(update: ValidatedReleaseUpdate) -> Bool {
        guard !isBusy else { return false }
        let sessionID = UUID()
        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapUpdate-\(sessionID.uuidString)", isDirectory: true)
        restorePromptOnCancellation = true
        activeUpdate = update
        state = .installing(sessionID)
        onStateChanged?()
        onStatus?(
            update,
            UpdateInstallStatus(message: L10n.tr("update.status.preparingDownload")),
            true
        )
        activeTask = Task { [weak self] in
            await self?.run(sessionID: sessionID, update: update, workDirectory: workDirectory)
        }
        return true
    }

    func cancel(restorePrompt: Bool) {
        guard case let .installing(sessionID) = state else { return }
        restorePromptOnCancellation = restorePrompt
        state = .cancelling(sessionID)
        if let activeUpdate {
            onStatus?(
                activeUpdate,
                UpdateInstallStatus(message: L10n.tr("update.status.stopping")),
                false
            )
        }
        onStateChanged?()
        activeTask?.cancel()
    }

    func handleApplicationTermination() {
        if case .installing = state { cancel(restorePrompt: false) }
        activeTask?.cancel()
    }

    private func run(sessionID: UUID, update: ValidatedReleaseUpdate, workDirectory: URL) async {
        do {
            let (staged, lease) = try await executePreCommit(
                sessionID: sessionID,
                update: update,
                workDirectory: workDirectory
            )
            await completeCommittedInstallation(
                sessionID: sessionID,
                update: update,
                staged: staged,
                lease: lease,
                workDirectory: workDirectory
            )
        } catch {
            acceptsDownloadProgress = false
            await Self.removeTemporaryDirectory(workDirectory)
            guard state.sessionID == sessionID else { return }
            let wasCancelled = Task.isCancelled || error is CancellationError
            resetToIdle(sessionID: sessionID)
            if wasCancelled {
                onCancelled?(update, restorePromptOnCancellation)
            } else {
                onFailure?(update, userMessage(for: error))
            }
        }
    }

    private func progressHandler(
        sessionID: UUID,
        update: ValidatedReleaseUpdate
    ) -> @MainActor (UpdateInstallProgress) -> Void {
        { [weak self] progress in
            guard let self, state == .installing(sessionID) else { return }
            switch progress {
            case let .status(phase, message):
                acceptsDownloadProgress = phase == .downloading
                onStatus?(update, UpdateInstallStatus(message: message), true)
            case let .download(downloadProgress):
                guard acceptsDownloadProgress else { return }
                onStatus?(
                    update,
                    UpdateInstallStatus(
                        message: downloadProgress.statusMessage,
                        downloadProgress: downloadProgress
                    ),
                    true
                )
            }
        }
    }

    private func executePreCommit(
        sessionID: UUID,
        update: ValidatedReleaseUpdate,
        workDirectory: URL
    ) async throws -> (StagedAppUpdate, InstallationScopeLease) {
        let onProgress = progressHandler(sessionID: sessionID, update: update)
        acceptsDownloadProgress = true
        defer { acceptsDownloadProgress = false }
        let extractedApp = try await driver.downloadAndExtract(
            update: update,
            workDirectory: workDirectory,
            onProgress: onProgress
        )
        acceptsDownloadProgress = false
        try Task.checkCancellation()

        onStatus?(
            update,
            UpdateInstallStatus(message: L10n.tr("update.status.preparingLocation")),
            true
        )
        let targetAppURL = targetAppURLProvider()
        let lease = try await accessProvider.acquireAccess(for: targetAppURL)
        do {
            try Task.checkCancellation()
            onStatus?(
                update,
                UpdateInstallStatus(message: L10n.tr("update.status.staging")),
                true
            )
            let staged = try await driver.prepareReplacement(
                update: update,
                extractedAppURL: extractedApp,
                targetAppURL: targetAppURL,
                installationDirectory: lease.directoryURL
            )
            do {
                try Task.checkCancellation()
            } catch {
                await driver.finishInstallation(staged)
                throw error
            }
            return (staged, lease)
        } catch {
            lease.release()
            throw error
        }
    }

    private func completeCommittedInstallation(
        sessionID: UUID,
        update: ValidatedReleaseUpdate,
        staged: StagedAppUpdate,
        lease: InstallationScopeLease,
        workDirectory: URL
    ) async {
        state = .restarting(sessionID)
        onStateChanged?()
        onRestarting?(update)
        do {
            try await driver.commitPreparedReplacement(staged)
        } catch {
            lease.release()
            await Self.removeTemporaryDirectory(workDirectory)
            resetToIdle(sessionID: sessionID)
            onFailure?(update, userMessage(for: error))
            return
        }

        if await driver.openNewApplication(at: staged.targetAppURL) {
            await driver.finishInstallation(staged)
            lease.release()
            await Self.removeTemporaryDirectory(workDirectory)
            guard state.sessionID == sessionID else { return }
            activeTask = nil
            activeUpdate = nil
            onStateChanged?()
            terminateApplication()
            return
        }

        await rollbackAfterFailedLaunch(
            sessionID: sessionID,
            update: update,
            staged: staged,
            lease: lease,
            workDirectory: workDirectory
        )
    }

    private func rollbackAfterFailedLaunch(
        sessionID: UUID,
        update: ValidatedReleaseUpdate,
        staged: StagedAppUpdate,
        lease: InstallationScopeLease,
        workDirectory: URL
    ) async {
        state = .rollingBack(sessionID)
        onStateChanged?()
        onStatus?(
            update,
            UpdateInstallStatus(message: L10n.tr("update.status.rollingBack")),
            false
        )
        do {
            try await driver.rollbackInstallation(staged)
            lease.release()
            await Self.removeTemporaryDirectory(workDirectory)
            resetToIdle(sessionID: sessionID)
            onFailure?(update, L10n.tr("update.error.launchFailedRestored"))
        } catch {
            // When UpdateInstaller's rollback swap fails, the backup directory is intentionally kept and the original
            // version remains at stagedAppURL.
            lease.release()
            await Self.removeTemporaryDirectory(workDirectory)
            let detail = userMessage(for: error)
            resetToIdle(sessionID: sessionID)
            onFailure?(update, L10n.format("update.error.launchFailedRollbackIncomplete", detail))
        }
    }

    private func resetToIdle(sessionID: UUID) {
        guard state.sessionID == sessionID else { return }
        acceptsDownloadProgress = false
        state = .idle
        activeTask = nil
        activeUpdate = nil
        onStateChanged?()
    }

    private nonisolated static func removeTemporaryDirectory(_ url: URL) async {
        _ = await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }.value
    }

    private func userMessage(for error: Error) -> String {
        if let installError = error as? UpdateInstallError {
            return installError.errorDescription ?? L10n.tr("update.error.autoInstallFailed")
        }
        return L10n.tr("update.error.installInterrupted")
    }
}
