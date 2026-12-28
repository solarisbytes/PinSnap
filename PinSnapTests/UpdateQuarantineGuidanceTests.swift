import Foundation
@testable import PinSnap
import Testing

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
private final class BoolGate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var storedValue: Bool?

    func wait() async -> Bool {
        if let storedValue { return storedValue }
        return await withCheckedContinuation { continuation = $0 }
    }

    func resolve(_ value: Bool) {
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: value)
        } else {
            storedValue = value
        }
    }
}

@MainActor
private final class RecordingInstallDriver: UpdateInstallDriving {
    let staged: StagedAppUpdate
    var openResult = true
    var events: [String] = []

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
        onProgress _: @escaping @MainActor (UpdateInstallProgress) -> Void
    ) async throws -> URL {
        URL(fileURLWithPath: "/tmp/mock-extracted.app")
    }

    func prepareReplacement(
        update _: ValidatedReleaseUpdate,
        extractedAppURL _: URL,
        targetAppURL _: URL,
        installationDirectory _: URL
    ) async throws -> StagedAppUpdate {
        events.append("prepare")
        return staged
    }

    func commitPreparedReplacement(_: StagedAppUpdate) async throws {
        events.append("commit")
    }

    func rollbackInstallation(_: StagedAppUpdate) async throws {
        events.append("rollback")
    }

    func finishInstallation(_: StagedAppUpdate) async {
        events.append("finish")
    }

    func attemptQuarantinedLaunch(at _: URL) {
        events.append("attemptLaunch")
    }

    func openNewApplication(at _: URL) async -> Bool {
        events.append("open")
        return openResult
    }
}

@MainActor
private final class TerminationCounter {
    private(set) var count = 0
    private(set) var didTerminate = false
    let latch = EventLatch()

    func terminate() {
        count += 1
        didTerminate = true
        latch.signal()
    }
}

@MainActor
private final class LeaseRecordingAccessProvider: DirectoryAccessProviding {
    private(set) var leases: [InstallationScopeLease] = []
    var allReleased: Bool { leases.allSatisfy(\.isReleased) }

    func acquireAccess(for targetAppURL: URL) async throws -> InstallationScopeLease {
        let lease = InstallationScopeLease(directoryURL: targetAppURL.deletingLastPathComponent())
        leases.append(lease)
        return lease
    }
}

@MainActor
struct UpdateQuarantineGuidanceTests {
    @Test("Flagged replacement pauses after commit; user continue finishes install and terminates")
    func flaggedContinueFinishesInstall() async throws {
        let harness = try makeHarness(quarantined: true)
        harness.coordinator.onQuarantineGuidance = { _, _, _ in
            harness.driver.events.append("guidance")
            return true
        }
        #expect(harness.coordinator.start(update: harness.update))
        await harness.termination.latch.wait()

        #expect(harness.driver.events == ["prepare", "commit", "guidance", "open", "finish"])
        #expect(harness.termination.count == 1)
        #expect(harness.access.allReleased)
    }

    @Test("Flagged replacement user decline rolls back without failure UI and without terminating")
    func flaggedDeclineRollsBack() async throws {
        let harness = try makeHarness(quarantined: true)
        var restoredMessages: [String] = []
        var failureMessages: [String] = []
        harness.coordinator.onQuarantineGuidance = { _, _, _ in false }
        harness.coordinator.onRollbackRestored = { _, message in
            restoredMessages.append(message)
            harness.termination.latch.signal()
        }
        harness.coordinator.onFailure = { _, message in failureMessages.append(message) }

        #expect(harness.coordinator.start(update: harness.update))
        await harness.termination.latch.wait()

        #expect(harness.driver.events == ["prepare", "commit", "rollback"])
        #expect(!harness.termination.didTerminate)
        #expect(restoredMessages == [L10n.tr("update.quarantine.rolledBack")])
        #expect(failureMessages.isEmpty)
        #expect(harness.access.allReleased)
        #expect(harness.coordinator.state == .idle)
        #expect(!harness.coordinator.shouldPreventInteractiveTermination)
    }

    @Test("Unflagged or unreadable bundles skip guidance and relaunch directly")
    func unflaggedOrUnreadableSkipsGuidance() async throws {
        for checkerResult in [false, nil] {
            let harness = try makeHarness(quarantined: checkerResult)
            harness.coordinator.onQuarantineGuidance = { _, _, _ in
                Issue.record("Guidance must not run for unflagged/unreadable bundles")
                return true
            }
            #expect(harness.coordinator.start(update: harness.update))
            await harness.termination.latch.wait()

            #expect(harness.driver.events == ["prepare", "commit", "open", "finish"])
            #expect(harness.termination.count == 1)
            #expect(harness.access.allReleased)
        }
    }

    @Test("Missing guidance handler on a flagged bundle rolls back instead of relaunching blindly")
    func missingGuidanceHandlerRollsBack() async throws {
        let harness = try makeHarness(quarantined: true)
        let restored = EventLatch()
        harness.coordinator.onQuarantineGuidance = nil
        harness.coordinator.onRollbackRestored = { _, _ in restored.signal() }

        #expect(harness.coordinator.start(update: harness.update))
        await restored.wait()

        #expect(harness.driver.events == ["prepare", "commit", "rollback"])
        #expect(!harness.termination.didTerminate)
        #expect(harness.access.allReleased)
    }

    @Test("Open System Settings registers one approval launch, opens settings, and leaves guidance open")
    func openSettingsActionDoesNotProceedOrRepeatLaunch() async throws {
        let harness = try makeHarness(quarantined: true)
        var settingsOpened = 0
        harness.coordinator.openQuarantineSettings = { settingsOpened += 1 }
        harness.coordinator.onQuarantineGuidance = { _, _, openSettings in
            openSettings()
            openSettings()
            return false
        }
        let restored = EventLatch()
        harness.coordinator.onRollbackRestored = { _, _ in restored.signal() }

        #expect(harness.coordinator.start(update: harness.update))
        await restored.wait()

        #expect(settingsOpened == 2)
        #expect(harness.driver.events == ["prepare", "commit", "attemptLaunch", "rollback"])
        #expect(!harness.coordinator.shouldPreventInteractiveTermination)
    }

    @Test("Task cancellation during guidance ignores a late proceed answer and rolls back")
    func cancellationDuringGuidanceRejectsLateProceed() async throws {
        let harness = try makeHarness(quarantined: true)
        let guidanceStarted = EventLatch()
        let gate = BoolGate()
        let restored = EventLatch()
        harness.coordinator.onQuarantineGuidance = { _, _, _ in
            guidanceStarted.signal()
            return await gate.wait()
        }
        harness.coordinator.onRollbackRestored = { _, _ in restored.signal() }

        #expect(harness.coordinator.start(update: harness.update))
        await guidanceStarted.wait()
        #expect(harness.coordinator.shouldPreventInteractiveTermination)
        harness.coordinator.handleApplicationTermination()
        gate.resolve(true)
        await restored.wait()

        #expect(harness.driver.events == ["prepare", "commit", "rollback"])
        #expect(!harness.termination.didTerminate)
        #expect(harness.access.allReleased)
    }

    @Test("Interactive Quit during guidance requests rollback instead of terminating mid-swap")
    func interactiveQuitDuringGuidanceRollsBack() async throws {
        let harness = try makeHarness(quarantined: true)
        let gate = BoolGate()
        let restored = EventLatch()
        harness.coordinator.dismissQuarantineGuidance = { gate.resolve(false) }
        harness.coordinator.onQuarantineGuidance = { _, _, _ in await gate.wait() }
        harness.coordinator.onRollbackRestored = { _, _ in restored.signal() }

        #expect(harness.coordinator.start(update: harness.update))
        while !harness.coordinator.shouldPreventInteractiveTermination {
            await Task.yield()
        }
        harness.coordinator.requestRollbackFromTermination()
        await restored.wait()

        #expect(harness.driver.events == ["prepare", "commit", "rollback"])
        #expect(!harness.termination.didTerminate)
        #expect(harness.coordinator.state == .idle)
        #expect(!harness.coordinator.shouldPreventInteractiveTermination)
    }

    @Test("Quarantine detection handles missing and unflagged bundles and shell-quotes removal commands")
    func quarantineDetectionAndCommandQuoting() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuarantineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        // A sandboxed test host attaches com.apple.quarantine to files it creates, so inject attribute reads here.
        let executableSuffix = "/Contents/MacOS/\(directory.lastPathComponent)"
        #expect(GatekeeperQuarantine.isFlagged(directory) { _ in false } == false)
        #expect(GatekeeperQuarantine.isFlagged(directory) { path in
            path.hasSuffix(executableSuffix)
        } == true)
        #expect(GatekeeperQuarantine.isFlagged(directory) { _ in nil } == nil)
        #expect(GatekeeperQuarantine.isFlagged(directory) { path in
            path.hasSuffix(executableSuffix) ? nil : false
        } == false)
        let missing = directory.appendingPathComponent("Missing.app")
        #expect(GatekeeperQuarantine.isFlagged(missing) { _ in false } == nil)

        let tricky = URL(fileURLWithPath: "/tmp/My Apps/O'Brien;$(touch pwn).app")
        #expect(
            GatekeeperQuarantine.removalCommand(for: tricky)
                == "xattr -dr com.apple.quarantine '/tmp/My Apps/O'\\''Brien;$(touch pwn).app'"
        )
    }

    @Test("New instance verification ignores the old process, wrong paths, and terminated instances")
    func newInstanceLaunchVerifierMatching() {
        let target = URL(fileURLWithPath: "/Applications/PinSnap.app")
        let other = URL(fileURLWithPath: "/tmp/PinSnap.app")
        let currentPID: pid_t = 42
        let candidates = [
            RunningInstanceCandidate(processIdentifier: currentPID, bundleURL: target, isTerminated: false),
            RunningInstanceCandidate(processIdentifier: 43, bundleURL: other, isTerminated: false),
            RunningInstanceCandidate(processIdentifier: 44, bundleURL: target, isTerminated: true),
            RunningInstanceCandidate(processIdentifier: 45, bundleURL: nil, isTerminated: false)
        ]
        #expect(!NewInstanceLaunchVerifier.containsNewInstance(
            candidates: candidates,
            excludedPIDs: [currentPID, 43],
            targetURL: target
        ))

        let withNew = candidates + [
            RunningInstanceCandidate(processIdentifier: 46, bundleURL: target, isTerminated: false)
        ]
        #expect(NewInstanceLaunchVerifier.containsNewInstance(
            candidates: withNew,
            excludedPIDs: [currentPID, 43],
            targetURL: target
        ))
        #expect(!NewInstanceLaunchVerifier.containsNewInstance(
            candidates: withNew,
            excludedPIDs: [currentPID, 43, 46],
            targetURL: target
        ))
    }

    // MARK: - Helpers

    @MainActor
    private struct GuidanceHarness {
        let coordinator: UpdateInstallCoordinator
        let driver: RecordingInstallDriver
        let access: LeaseRecordingAccessProvider
        let update: ValidatedReleaseUpdate
        let termination: TerminationCounter
    }

    private func makeHarness(quarantined: Bool?) throws -> GuidanceHarness {
        let update = try makeUpdate(version: "0.2.0")
        let driver = RecordingInstallDriver(target: URL(fileURLWithPath: "/tmp/QuarantineGuidanceTests.app"))
        let access = LeaseRecordingAccessProvider()
        let termination = TerminationCounter()
        let coordinator = UpdateInstallCoordinator(
            driver: driver,
            accessProvider: access,
            targetAppURLProvider: { driver.staged.targetAppURL },
            quarantineChecker: { _ in quarantined },
            terminateApplication: { termination.terminate() }
        )
        return GuidanceHarness(
            coordinator: coordinator,
            driver: driver,
            access: access,
            update: update,
            termination: termination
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
