import CoreMedia
import Foundation
@testable import PinSnap
import Testing

private func makeBoundedWriter(
    backend: GatedFirstAppendBackend,
    cap: Int
) -> VideoAssetWriter {
    VideoAssetWriter(
        testingBackend: backend,
        callbacks: VideoWriterCallbacks(
            onFirstFrameAppended: {},
            onDropWarning: { _ in },
            onFailure: { _ in }
        ),
        fps: 30,
        maxPendingAdmissions: cap
    )
}

struct RoundTwoWriterAdmissionTests {
    @Test("CR2-01 default cap 12 bounds admitted sample buffers while backend append is blocked")
    func defaultAdmissionCapBoundsBacklog() async throws {
        let backend = GatedFirstAppendBackend()
        let writer = makeBoundedWriter(backend: backend, cap: 12)
        let totalFrames = 100
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 0, timescale: 30)),
            status: .complete
        )
        #expect(backend.waitForBlockedAppend())
        for index in 1 ..< totalFrames {
            let pts = CMTime(value: CMTimeValue(index), timescale: 30)
            try writer.append(
                sampleBuffer: TestSampleBufferFactory.make(pts: pts),
                status: .complete
            )
        }
        backend.releaseBlockedAppend()
        let summary = await writer.currentSummary()
        #expect(backend.appendedCount == 12)
        #expect(summary.appendedFrameCount == 12)
        #expect(summary.droppedFrameCount == totalFrames - 12)
        #expect(backend.appendedCount <= 13)
        writer.cancel()
    }

    @Test("CR2-01 small custom cap 3 rejects 97 of 100 and drains cleanly on finish")
    func smallAdmissionCapAndDrain() async throws {
        let backend = GatedFirstAppendBackend()
        let writer = makeBoundedWriter(backend: backend, cap: 3)
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 0, timescale: 30)),
            status: .complete
        )
        #expect(backend.waitForBlockedAppend())
        for index in 1 ..< 100 {
            let pts = CMTime(value: CMTimeValue(index), timescale: 30)
            try writer.append(
                sampleBuffer: TestSampleBufferFactory.make(pts: pts),
                status: .complete
            )
        }
        backend.releaseBlockedAppend()
        let result = try await withCheckedContinuation { continuation in
            writer.finish { continuation.resume(returning: $0) }
        }.get()
        #expect(result.appendedFrameCount == 3)
        #expect(result.droppedFrameCount == 97)
        #expect(backend.appendedCount == 3)
    }

    @Test("CR2-01 graceful finish with fewer pending frames than cap saves all admitted frames")
    func gracefulFinishBelowCapSavesAdmitted() async throws {
        let backend = GatedFirstAppendBackend()
        let writer = makeBoundedWriter(backend: backend, cap: 12)
        try writer.append(
            sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(value: 0, timescale: 30)),
            status: .complete
        )
        #expect(backend.waitForBlockedAppend())
        for index in 1 ..< 5 {
            let pts = CMTime(value: CMTimeValue(index), timescale: 30)
            try writer.append(
                sampleBuffer: TestSampleBufferFactory.make(pts: pts),
                status: .complete
            )
        }
        let finishTask = Task { () -> Result<VideoWriterSummary, Error> in
            await withCheckedContinuation { continuation in
                writer.finish { continuation.resume(returning: $0) }
            }
        }
        backend.releaseBlockedAppend()
        let summary = try await finishTask.value.get()
        #expect(summary.appendedFrameCount == 5)
        #expect(summary.droppedFrameCount == 0)
        #expect(backend.appendedCount == 5)
    }
}

@MainActor
private func recordStateSnapshots(
    _ coordinator: RecordingCoordinator,
    into box: R1LockBox<[Bool]>
) {
    coordinator.onStateChanged = { [weak coordinator] in
        guard let coordinator else { return }
        box.update { $0.append(coordinator.isSessionActive) }
    }
}

@MainActor
private func startFirstFrame(
    _ fixture: RecordingCoordinatorFixture,
    _ coordinator: RecordingCoordinator,
    emitFrame: Bool = true
) async throws {
    coordinator.start(request: fixture.makeRequest())
    await coordinator.startSourceTask?.value
    if emitFrame {
        let source = try #require(fixture.sources.last)
        try source.emitFrame(pts: CMTime(value: 1, timescale: 30), status: .complete)
        #expect(await drainMainActor { coordinator.state == .recording })
    }
}

@MainActor
struct RoundTwoRecordingNotificationTests {
    @Test("CR2-06 terminal transitions notify after isSessionActive becomes false")
    func terminalNotificationsSeeSettledState() async throws {
        let cancelFixture = try RecordingCoordinatorFixture()
        let cancelCoordinator = cancelFixture.makeCoordinator()
        try await startFirstFrame(cancelFixture, cancelCoordinator)
        let cancelSnapshots = R1LockBox<[Bool]>([])
        recordStateSnapshots(cancelCoordinator, into: cancelSnapshots)
        cancelCoordinator.cancelRecording()
        #expect(cancelSnapshots.get().last == false)

        let writerFailureFixture = try RecordingCoordinatorFixture()
        let failingCoordinator = RecordingCoordinator(
            preferencesStore: writerFailureFixture.preferencesStore,
            savePreferencesStore: writerFailureFixture.savePreferencesStore,
            stagingDirectoryURL: writerFailureFixture.stagingDirectory,
            isPermissionGrantedProvider: { true },
            sourceFactory: { _ in FakeScreenStreamSource() },
            writerFactory: { _, _, _, _ in nil },
            hudFactory: { FakeRecordingHUD() },
            automaticallySchedulesTimer: false
        )
        let failureSnapshots = R1LockBox<[Bool]>([])
        recordStateSnapshots(failingCoordinator, into: failureSnapshots)
        failingCoordinator.start(request: writerFailureFixture.makeRequest())
        #expect(failingCoordinator.state == .idle)
        #expect(failureSnapshots.get().last == false)

        try await assertStreamStopSnapshots(reason: .failed, expected: .interrupted(.failed))
        try await assertStreamStopSnapshots(
            reason: .permissionRevoked,
            expected: .interrupted(.permissionRevoked),
            withFrame: false
        )
    }

    @Test("CR2-06 successful finish notifies settled inactive state and menu state matches")
    func finishSuccessNotificationIsSettled() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = fixture.makeCoordinator()
        try await startFirstFrame(fixture, coordinator)
        let snapshots = R1LockBox<[Bool]>([])
        recordStateSnapshots(coordinator, into: snapshots)
        coordinator.stopRecording()
        await coordinator.finishTask?.value
        #expect(coordinator.state == .finished)
        #expect(snapshots.get().last == false)
        let menuState = StatusMenuState(
            shortcuts: [:],
            permissionGranted: true,
            hasActiveSession: false,
            isRecordingActive: snapshots.get().last ?? true
        )
        #expect(!menuState.isRecordingActive)
    }

    private func assertStreamStopSnapshots(
        reason: RecordingInterruptionReason,
        expected: RecordingSessionState,
        withFrame: Bool = true
    ) async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = fixture.makeCoordinator()
        try await startFirstFrame(fixture, coordinator, emitFrame: withFrame)
        let snapshots = R1LockBox<[Bool]>([])
        recordStateSnapshots(coordinator, into: snapshots)
        coordinator.handleStreamStopped(reason, generation: coordinator.machine.generation)
        await coordinator.finishTask?.value
        #expect(coordinator.state == expected)
        #expect(snapshots.get().last == false)
    }
}

struct RoundTwoFilterAndMoveTests {
    private func makeSource(critical: [Int]) -> ScreenRecordingSource {
        let spec = RecordingStreamSpec(
            displayID: 99,
            geometry: RecordingGeometry(
                pixelCropRect: CGRect(x: 0, y: 0, width: 100, height: 80),
                sourceRect: CGRect(x: 0, y: 0, width: 100, height: 80),
                width: 100,
                height: 80
            ),
            configuration: RecordingConfiguration(),
            excludedWindowNumbers: [10, 999_999],
            criticalExcludedWindowNumbers: critical
        )
        return ScreenRecordingSource(spec: spec, permissionGrantedProvider: { true })
    }

    @Test("CR2-07 stale closed ID absent from content does not trigger extra filter refreshes")
    func staleClosedIDMatchesOnFirstAttempt() async {
        let source = makeSource(critical: [10])
        source.filterRetrySleeper = { _ in }
        let fetches = R1LockBox(0)
        let updates = R1LockBox(0)
        source.filterUpdateOperationOverride = {
            fetches.update { $0 += 1 }
            updates.update { $0 += 1 }
            return ScreenRecordingSource.isFilterExclusionSatisfied(
                contentWindowIDs: [10],
                matchedExcludedWindowIDs: [10],
                requestedExcludedWindowIDs: [10, 999_999],
                criticalExcludedWindowIDs: [10]
            )
        }
        source.scheduleFilterRefresh()
        await source.currentFilterUpdateTask()?.value
        #expect(fetches.get() == 1 && updates.get() == 1)
        source.stop()
    }

    @Test("CR2-07 missing critical HUD retries once until HUD appears in snapshot")
    func criticalHUDLateRegistrationRetries() async {
        let source = makeSource(critical: [10])
        source.filterRetrySleeper = { _ in }
        let attempts = R1LockBox(0)
        let matchedIDs = R1LockBox<[Set<Int>]>([])
        source.filterUpdateOperationOverride = {
            let attempt = attempts.update { value -> Int in
                value += 1
                return value
            }
            let contentIDs: Set<Int> = attempt == 1 ? [20] : [10, 20]
            let matched: Set<Int> = contentIDs.contains(10) ? [10] : []
            matchedIDs.update { $0.append(matched) }
            return ScreenRecordingSource.isFilterExclusionSatisfied(
                contentWindowIDs: contentIDs,
                matchedExcludedWindowIDs: matched,
                requestedExcludedWindowIDs: [10, 999_999],
                criticalExcludedWindowIDs: [10]
            )
        }
        source.scheduleFilterRefresh()
        await source.currentFilterUpdateTask()?.value
        #expect(attempts.get() == 2)
        #expect(matchedIDs.get() == [[], [10]])
        source.stop()
    }

    @Test("CR2-08 cross-volume copy plus sibling move succeeds and cleans staging and partial")
    func crossVolumeFallbackSuccess() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CR2MoveSuccess-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging.partial.mp4")
        let destination = root.appendingPathComponent("out.mp4")
        let payload = Data("cross-volume-payload".utf8)
        try payload.write(to: staging)
        var operations = RecordingFileLifecycle.liveMoveOperations()
        operations.moveItem = { source, target in
            if source == staging { throw CocoaError(.fileWriteInvalidFileName) }
            try FileManager.default.moveItem(at: source, to: target)
        }
        try RecordingFileLifecycle.moveStagedFile(
            from: staging,
            to: destination,
            replacingExisting: false,
            operations: operations
        )
        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(try Data(contentsOf: destination) == payload)
        #expect(!FileManager.default.fileExists(atPath: staging.path))
        let remaining = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(!remaining.contains { $0.hasSuffix(".partial.mp4") })
    }

    @Test("CR2-08 replaceItem failure preserves original bytes and removes hidden sibling")
    func replaceFailureRollsBackSibling() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CR2MoveRollback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging.partial.mp4")
        let destination = root.appendingPathComponent("existing.mp4")
        let original = Data("ORIGINAL-SENTINEL".utf8)
        try Data("new-video-bytes".utf8).write(to: staging)
        try original.write(to: destination)
        var operations = RecordingFileLifecycle.liveMoveOperations()
        operations.moveItem = { _, _ in throw CocoaError(.fileWriteUnknown) }
        operations.replaceItem = { _, _ in throw CocoaError(.fileWriteUnknown) }
        #expect(throws: (any Error).self) {
            try RecordingFileLifecycle.moveStagedFile(
                from: staging,
                to: destination,
                replacingExisting: true,
                operations: operations
            )
        }
        #expect(try Data(contentsOf: destination) == original)
        #expect(FileManager.default.fileExists(atPath: staging.path))
        let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(Set(entries) == Set([destination.lastPathComponent, staging.lastPathComponent]))
    }
}
