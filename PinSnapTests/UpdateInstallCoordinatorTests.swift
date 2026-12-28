import Foundation
@testable import PinSnap
import Testing

@MainActor
private final class AsyncGate<T: Sendable> {
    private var continuation: CheckedContinuation<T, Error>?
    private var storedResult: Result<T, Error>?

    func wait() async throws -> T {
        if let storedResult {
            self.storedResult = nil
            return try storedResult.get()
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func resolve(_ result: Result<T, Error>) {
        if let continuation {
            self.continuation = nil
            continuation.resume(with: result)
        } else {
            storedResult = result
        }
    }
}

@MainActor
private final class EventLatch {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isSignaled = false

    func wait() async {
        if isSignaled { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func signal() {
        guard !isSignaled else { return }
        isSignaled = true
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
private final class MockInstallDriver: UpdateInstallDriving {
    var onPrepare: ((StagedAppUpdate) async throws -> StagedAppUpdate)?
    var onCommit: ((StagedAppUpdate) async throws -> Void)?
    var onRollback: ((StagedAppUpdate) async throws -> Void)?
    var openResult = true
    var events: [String] = []
    var prepareCount = 0
    var commitCount = 0
    var rollbackCount = 0
    var finished: [StagedAppUpdate] = []
    var downloadEvents: [UpdateInstallProgress] = []
    var lateDownloadProgress: UpdateDownloadProgress?
    var downloadError: Error?
    let staged: StagedAppUpdate

    init(target: URL) {
        let stageDir = target.deletingLastPathComponent().appendingPathComponent(".PinSnapUpdate-test")
        staged = StagedAppUpdate(
            targetAppURL: target,
            stageDirectoryURL: stageDir,
            stagedAppURL: stageDir.appendingPathComponent("PinSnap.app")
        )
    }

    func downloadAndExtract(
        update _: ValidatedReleaseUpdate,
        workDirectory: URL,
        onProgress: @escaping @MainActor (UpdateInstallProgress) -> Void
    ) async throws -> URL {
        for event in downloadEvents {
            onProgress(event)
        }
        if let lateDownloadProgress {
            Task { @MainActor in
                onProgress(.download(lateDownloadProgress))
            }
        }
        if let downloadError {
            let bulk = workDirectory.appendingPathComponent("Bulk", isDirectory: true)
            try? FileManager.default.createDirectory(at: bulk, withIntermediateDirectories: true)
            for index in 0 ..< 200 {
                try? Data("x".utf8).write(to: bulk.appendingPathComponent("\(index)"))
            }
            throw downloadError
        }
        return URL(fileURLWithPath: "/tmp/mock-extracted.app")
    }

    func prepareReplacement(
        update _: ValidatedReleaseUpdate,
        extractedAppURL _: URL,
        targetAppURL _: URL,
        installationDirectory _: URL
    ) async throws -> StagedAppUpdate {
        prepareCount += 1
        if let onPrepare { return try await onPrepare(staged) }
        return staged
    }

    func commitPreparedReplacement(_ staged: StagedAppUpdate) async throws {
        commitCount += 1
        events.append("commit")
        if let onCommit { try await onCommit(staged) }
    }

    func rollbackInstallation(_ staged: StagedAppUpdate) async throws {
        rollbackCount += 1
        if let onRollback { try await onRollback(staged) }
    }

    func finishInstallation(_ staged: StagedAppUpdate) async {
        finished.append(staged)
        events.append("finish")
    }

    func attemptQuarantinedLaunch(at _: URL) {}

    func openNewApplication(at _: URL) async -> Bool {
        events.append("open")
        return openResult
    }
}

@MainActor
private final class MockAccessProvider: DirectoryAccessProviding {
    var beforeReturn: (() async throws -> Void)?
    private(set) var leases: [InstallationScopeLease] = []
    var allLeasesReleased: Bool { leases.allSatisfy(\.isReleased) }

    func acquireAccess(for targetAppURL: URL) async throws -> InstallationScopeLease {
        try await beforeReturn?()
        let lease = InstallationScopeLease(directoryURL: targetAppURL.deletingLastPathComponent())
        leases.append(lease)
        return lease
    }
}

@MainActor
struct UpdateInstallCoordinatorTests {
    @Test(
        "Cancelling slow prepare stays busy until old task exits, rejects B, and reports cancellation once"
    )
    func cancelWaitsForSlowPreparationAndRejectsConcurrentB() async throws {
        let updateA = try makeUpdate(version: "0.2.0")
        let updateB = try makeUpdate(version: "0.3.0")
        let target = URL(fileURLWithPath: "/tmp/CoordinatorTests.app")
        let driver = MockInstallDriver(target: target)
        let access = MockAccessProvider()
        let gate = AsyncGate<StagedAppUpdate>()
        let prepareStarted = EventLatch()
        let cancelledLatch = EventLatch()
        driver.onPrepare = { _ in
            prepareStarted.signal()
            return try await gate.wait()
        }
        let coordinator = makeCoordinator(driver: driver, access: access) {}
        var cancelledEvents: [(Bool, String)] = []
        var failures = 0
        coordinator.onCancelled = { update, restore in
            cancelledEvents.append((restore, update.displayVersion))
            cancelledLatch.signal()
        }
        coordinator.onFailure = { _, _ in failures += 1 }

        #expect(coordinator.start(update: updateA))
        await prepareStarted.wait()
        coordinator.cancel(restorePrompt: true)
        #expect(coordinator.isBusy)
        #expect(!coordinator.start(update: updateB))

        gate.resolve(.success(driver.staged))
        await cancelledLatch.wait()
        #expect(coordinator.state == .idle)
        #expect(driver.prepareCount == 1)
        #expect(driver.commitCount == 0)
        #expect(driver.finished == [driver.staged])
        #expect(access.allLeasesReleased)
        #expect(cancelledEvents.count == 1)
        #expect(cancelledEvents.first?.0 == true)
        #expect(failures == 0)
    }

    @Test(
        "Cancel during suspended auth panel: late panel return cancels check, releases lease, skips staging"
    )
    func cancellationAfterAccessResumeReleasesLeaseBeforePrepare() async throws {
        let updateA = try makeUpdate(version: "0.2.0")
        let driver = MockInstallDriver(target: URL(fileURLWithPath: "/tmp/CoordinatorTests.app"))
        let access = MockAccessProvider()
        let gate = AsyncGate<Void>()
        let accessStarted = EventLatch()
        let cancelledLatch = EventLatch()
        access.beforeReturn = {
            accessStarted.signal()
            try await gate.wait()
        }
        let coordinator = makeCoordinator(driver: driver, access: access) {}
        coordinator.onCancelled = { _, _ in cancelledLatch.signal() }

        #expect(coordinator.start(update: updateA))
        await accessStarted.wait()
        coordinator.cancel(restorePrompt: false)
        gate.resolve(.success(()))
        await cancelledLatch.wait()

        #expect(coordinator.state == .idle)
        #expect(driver.prepareCount == 0)
        #expect(driver.commitCount == 0)
        #expect(driver.finished.isEmpty)
        #expect(access.leases.count == 1)
        #expect(access.leases.first?.isReleased == true)
    }

    @Test(
        "New version launch failure enters rollback; block re-entry/cancel until done; failure keeps path"
    )
    func rollbackBlocksReentryAndPreservesBackupOnFailure() async throws {
        let updateA = try makeUpdate(version: "0.2.0")
        let updateB = try makeUpdate(version: "0.3.0")
        let driver = MockInstallDriver(target: URL(fileURLWithPath: "/tmp/CoordinatorTests.app"))
        driver.openResult = false
        let access = MockAccessProvider()
        let rollbackBox = AsyncGate<Void>()
        let rollbackStarted = EventLatch()
        let failureLatch = EventLatch()
        driver.onRollback = { _ in
            rollbackStarted.signal()
            try await rollbackBox.wait()
        }
        let coordinator = makeCoordinator(driver: driver, access: access) {}
        var failureMessages: [String] = []
        coordinator.onFailure = { _, message in
            failureMessages.append(message)
            failureLatch.signal()
        }

        #expect(coordinator.start(update: updateA))
        await rollbackStarted.wait()
        #expect(driver.rollbackCount == 1)
        #expect(!coordinator.start(update: updateB))
        coordinator.cancel(restorePrompt: true)

        rollbackBox.resolve(.failure(UpdateInstallError.restoreFailed(backupPath: "/protected/old.app")))
        await failureLatch.wait()
        #expect(coordinator.state == .idle)
        #expect(driver.finished.isEmpty)
        #expect(driver.rollbackCount == 1)
        #expect(failureMessages.count == 1)
        #expect(failureMessages.first?.contains("/protected/old.app") == true)
        #expect(access.allLeasesReleased)
    }

    @Test(
        "Return to idle and allow next install only after rollback succeeds; new installs stay rejected until then"
    )
    func successfulRollbackCompletesBeforeNextStart() async throws {
        let updateA = try makeUpdate(version: "0.2.0")
        let updateB = try makeUpdate(version: "0.3.0")
        let driver = MockInstallDriver(target: URL(fileURLWithPath: "/tmp/CoordinatorTests.app"))
        driver.openResult = false
        let rollbackBox = AsyncGate<Void>()
        let rollbackStarted = EventLatch()
        let failureLatch = EventLatch()
        driver.onRollback = { _ in
            rollbackStarted.signal()
            try await rollbackBox.wait()
        }
        let coordinator = makeCoordinator(driver: driver, access: MockAccessProvider()) {}
        coordinator.onFailure = { _, _ in failureLatch.signal() }

        #expect(coordinator.start(update: updateA))
        await rollbackStarted.wait()
        #expect(!coordinator.start(update: updateB))
        rollbackBox.resolve(.success(()))
        await failureLatch.wait()
        #expect(coordinator.state == .idle)
        #expect(driver.rollbackCount == 1)
    }

    @Test(
        "After new instance launches, wait for old bundle cleanup before exit; state stays restarting until exit call"
    )
    func successfulLaunchFinishesCleanupBeforeTerminate() async throws {
        let updateA = try makeUpdate(version: "0.2.0")
        let updateB = try makeUpdate(version: "0.3.0")
        let driver = MockInstallDriver(target: URL(fileURLWithPath: "/tmp/CoordinatorTests.app"))
        let access = MockAccessProvider()
        let terminated = EventLatch()
        let coordinator = makeCoordinator(driver: driver, access: access) {
            driver.events.append("terminate")
            terminated.signal()
        }

        #expect(coordinator.start(update: updateA))
        await terminated.wait()
        #expect(coordinator.state.isBusy)
        #expect(!coordinator.start(update: updateB))
        #expect(driver.commitCount == 1)
        #expect(driver.finished == [driver.staged])
        #expect(access.allLeasesReleased)

        #expect(driver.events == ["commit", "open", "finish", "terminate"])
        #expect(coordinator.state != .idle)
    }

    @Test("Download progress is phase-gated, forwarded with sizes, and late events are ignored")
    func downloadProgressForwarded() async throws {
        let update = try makeUpdate(version: "0.3.0")
        let driver = MockInstallDriver(target: URL(fileURLWithPath: "/tmp/CoordinatorTests.app"))
        let progress = UpdateDownloadProgress(downloadedBytes: 512, totalBytes: 1024)
        let lateProgress = UpdateDownloadProgress(downloadedBytes: 1024, totalBytes: 1024)
        driver.downloadEvents = [
            .status(.downloading, "arbitrary downloading copy"),
            .download(progress),
            .status(.verifying, "arbitrary verifying copy"),
            .download(lateProgress)
        ]
        let terminated = EventLatch()
        let coordinator = makeCoordinator(driver: driver, access: MockAccessProvider()) {
            terminated.signal()
        }
        var statuses: [UpdateInstallStatus] = []
        coordinator.onStatus = { _, status, _ in statuses.append(status) }

        #expect(coordinator.start(update: update))
        await terminated.wait()

        let progressStatuses = statuses.filter { $0.downloadProgress != nil }
        #expect(progressStatuses.count == 1)
        #expect(progressStatuses.first?.downloadProgress == progress)
        #expect(progressStatuses.first?.message == progress.statusMessage)
        #expect(statuses.contains {
            $0.message == "arbitrary verifying copy" && $0.downloadProgress == nil
        })
    }

    @Test("Late download progress after a failed download is ignored during cleanup")
    func lateDownloadProgressAfterFailureIgnored() async throws {
        let update = try makeUpdate(version: "0.3.0")
        let driver = MockInstallDriver(target: URL(fileURLWithPath: "/tmp/CoordinatorTests.app"))
        let lateProgress = UpdateDownloadProgress(downloadedBytes: 1024, totalBytes: 2048)
        driver.downloadEvents = [.status(.downloading, L10n.tr("update.progress.downloading"))]
        driver.lateDownloadProgress = lateProgress
        driver.downloadError = UpdateInstallError.badHTTPStatus(503)
        let failure = EventLatch()
        let coordinator = makeCoordinator(driver: driver, access: MockAccessProvider()) {}
        coordinator.onFailure = { _, _ in failure.signal() }
        var statuses: [UpdateInstallStatus] = []
        coordinator.onStatus = { _, status, _ in statuses.append(status) }

        #expect(coordinator.start(update: update))
        await failure.wait()
        #expect(coordinator.state == .idle)
        #expect(!statuses.contains {
            $0.downloadProgress == lateProgress || $0.message == lateProgress.statusMessage
        })
    }

    private func makeCoordinator(
        driver: MockInstallDriver,
        access: MockAccessProvider,
        terminate: @escaping @MainActor () -> Void
    ) -> UpdateInstallCoordinator {
        UpdateInstallCoordinator(
            driver: driver,
            accessProvider: access,
            targetAppURLProvider: { driver.staged.targetAppURL },
            terminateApplication: terminate
        )
    }

    private func makeUpdate(version: String) throws -> ValidatedReleaseUpdate {
        let payload: [String: Any] = [
            "version": version,
            "downloadURL": "https://github.com/solarisbytes/PinSnap/releases/download/v\(version)/a.zip",
            "releaseNotesURL": "https://github.com/solarisbytes/PinSnap/releases/tag/v\(version)",
            "sha256": String(repeating: "a", count: 64)
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try UpdateManifestValidator.decodeAndValidate(data: data, repositorySlug: "solarisbytes/PinSnap")
    }
}
