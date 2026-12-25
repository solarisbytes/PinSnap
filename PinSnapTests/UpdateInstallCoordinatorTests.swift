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
        workDirectory _: URL,
        onProgress _: @escaping @MainActor (String) -> Void
    ) async throws -> URL {
        URL(fileURLWithPath: "/tmp/mock-extracted.app")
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
