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

/// Single active install session state machine: after cancellation, waits for the old task to fully clean up before
/// returning to idle so old-task teardown cannot clear a new task.
@MainActor
final class UpdateInstallCoordinator {
    private let driver: any UpdateInstallDriving
    private let accessProvider: any DirectoryAccessProviding
    private let terminateApplication: @MainActor () -> Void
    private let targetAppURLProvider: @MainActor () -> URL
    /// Reads the Gatekeeper quarantine state of the replaced bundle; `nil` means "cannot determine" and is
    /// treated as unflagged to preserve the legacy flow. Injectable for tests.
    var quarantineChecker: @MainActor (URL) -> Bool?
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
    var onRollbackRestored: ((ValidatedReleaseUpdate, String) -> Void)?
    /// Presents non-modal Gatekeeper unblock guidance for a flagged replacement and returns whether to proceed
    /// with the relaunch (`false`, a missing handler, or a dismissed window triggers rollback). The third argument
    /// registers a Gatekeeper block and opens Privacy & Security without ending the guidance session.
    var onQuarantineGuidance: (@MainActor (ValidatedReleaseUpdate, URL, @escaping @MainActor () -> Void) async -> Bool)?
    var openQuarantineSettings: (@MainActor () -> Void)?
    var dismissQuarantineGuidance: (@MainActor () -> Void)?

    var isBusy: Bool { state.isBusy }

    /// Once replacement has been committed, quitting must not race the relaunch/rollback or leave staging cleanup
    /// to delete the displaced old bundle. `isRelaunching` remains the app's intentional-exit bypass.
    var shouldPreventInteractiveTermination: Bool {
        switch state {
        case .restarting, .rollingBack: true
        case .idle, .installing, .cancelling: false
        }
    }

    init(
        driver: any UpdateInstallDriving = LiveUpdateInstallDriver(),
        accessProvider: any DirectoryAccessProviding = InstallationAccessProvider(),
        targetAppURLProvider: @escaping @MainActor () -> URL = { Bundle.main.bundleURL },
        quarantineChecker: @escaping @MainActor (URL) -> Bool? = { GatekeeperQuarantine.isFlagged($0) },
        terminateApplication: @escaping @MainActor () -> Void
    ) {
        self.driver = driver
        self.accessProvider = accessProvider
        self.targetAppURLProvider = targetAppURLProvider
        self.quarantineChecker = quarantineChecker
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
        dismissQuarantineGuidance?()
        if case .installing = state { cancel(restorePrompt: false) }
        activeTask?.cancel()
    }

    /// Used by interactive Quit (Cmd+Q / menu Quit) while post-commit work is in progress: closes any quarantine
    /// guidance as a rollback choice so the previous version is restored before the user quits again.
    func requestRollbackFromTermination() {
        dismissQuarantineGuidance?()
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

        guard await performQuarantineGuidanceIfNeeded(
            sessionID: sessionID,
            update: update,
            staged: staged,
            lease: lease,
            workDirectory: workDirectory
        ) else { return }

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

        await performRollback(
            RollbackContext(
                sessionID: sessionID,
                update: update,
                staged: staged,
                lease: lease,
                workDirectory: workDirectory,
                successMessage: L10n.tr("update.error.launchFailedRestored")
            ),
            isUserCancellation: false
        )
    }
}

private extension UpdateInstallCoordinator {
    struct RollbackContext {
        let sessionID: UUID
        let update: ValidatedReleaseUpdate
        let staged: StagedAppUpdate
        let lease: InstallationScopeLease
        let workDirectory: URL
        let successMessage: String
    }

    /// The sandbox cannot clear quarantine on a replacement, so a flagged replacement pauses for user guidance.
    /// Any decline, dismissal, missing handler, or task cancellation rolls back and returns false.
    func performQuarantineGuidanceIfNeeded(
        sessionID: UUID,
        update: ValidatedReleaseUpdate,
        staged: StagedAppUpdate,
        lease: InstallationScopeLease,
        workDirectory: URL
    ) async -> Bool {
        guard quarantineChecker(staged.targetAppURL) == true else { return true }
        onStatus?(
            update,
            UpdateInstallStatus(message: L10n.tr("update.status.quarantineGuidance")),
            false
        )
        var didAttemptApprovalLaunch = false
        let openSettingsAction: @MainActor () -> Void = { [weak self, driver] in
            guard let self else { return }
            if !didAttemptApprovalLaunch {
                didAttemptApprovalLaunch = true
                driver.attemptQuarantinedLaunch(at: staged.targetAppURL)
            }
            openQuarantineSettings?()
        }
        let proceed = await onQuarantineGuidance?(update, staged.targetAppURL, openSettingsAction) ?? false
        guard proceed, !Task.isCancelled, state.sessionID == sessionID else {
            await performRollback(
                RollbackContext(
                    sessionID: sessionID,
                    update: update,
                    staged: staged,
                    lease: lease,
                    workDirectory: workDirectory,
                    successMessage: L10n.tr("update.quarantine.rolledBack")
                ),
                isUserCancellation: true
            )
            return false
        }
        return true
    }

    func performRollback(_ context: RollbackContext, isUserCancellation: Bool) async {
        state = .rollingBack(context.sessionID)
        onStateChanged?()
        onStatus?(
            context.update,
            UpdateInstallStatus(message: L10n.tr("update.status.rollingBack")),
            false
        )
        do {
            try await driver.rollbackInstallation(context.staged)
        } catch {
            // When UpdateInstaller's rollback swap fails, the backup directory is intentionally kept and the original
            // version remains at stagedAppURL.
            let detail = userMessage(for: error)
            await finishRollbackCleanup(context)
            onFailure?(context.update, L10n.format("update.error.launchFailedRollbackIncomplete", detail))
            return
        }
        await finishRollbackCleanup(context)
        if isUserCancellation {
            onRollbackRestored?(context.update, context.successMessage)
        } else {
            onFailure?(context.update, context.successMessage)
        }
    }

    func finishRollbackCleanup(_ context: RollbackContext) async {
        context.lease.release()
        await Self.removeTemporaryDirectory(context.workDirectory)
        resetToIdle(sessionID: context.sessionID)
    }

    func resetToIdle(sessionID: UUID) {
        guard state.sessionID == sessionID else { return }
        acceptsDownloadProgress = false
        state = .idle
        activeTask = nil
        activeUpdate = nil
        onStateChanged?()
    }

    nonisolated static func removeTemporaryDirectory(_ url: URL) async {
        _ = await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }.value
    }

    func userMessage(for error: Error) -> String {
        if let installError = error as? UpdateInstallError {
            return installError.errorDescription ?? L10n.tr("update.error.autoInstallFailed")
        }
        return L10n.tr("update.error.installInterrupted")
    }
}
