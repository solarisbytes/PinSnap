import AVFoundation
import CoreMedia
import Foundation
@testable import PinSnap
import ScreenCaptureKit
import Testing

@MainActor
struct RoundOneRecordingRegressionTests {
    @Test("R1-06 real VideoAssetWriter Stop in preparing drains queued appends before finish and saves frames")
    func realWriterQueueBacklogDrainedOnPreparingStop() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let backend = GatedFirstAppendBackend()
        let writerBox = R1RecBox<VideoAssetWriter?>(nil)
        let coordinator = RecordingCoordinator(
            preferencesStore: fixture.preferencesStore,
            savePreferencesStore: fixture.savePreferencesStore,
            stagingDirectoryURL: fixture.stagingDirectory,
            isPermissionGrantedProvider: { true },
            sourceFactory: { _ in FakeScreenStreamSource() },
            writerFactory: { staging, _, config, callbacks in
                try? Data("staging-mp4".utf8).write(to: staging)
                let writer = VideoAssetWriter(testingBackend: backend, callbacks: callbacks, fps: config.fps)
                writerBox.update { $0 = writer }
                return writer
            },
            hudFactory: { FakeRecordingHUD() },
            automaticallySchedulesTimer: false
        )
        coordinator.start(request: fixture.makeRequest())
        await coordinator.startSourceTask?.value
        let source = try #require(coordinator.activeSource as? FakeScreenStreamSource)
        try source.emitFrame(pts: CMTime(value: 0, timescale: 30), status: .complete)
        try source.emitFrame(pts: CMTime(value: 1, timescale: 30), status: .complete)
        #expect(backend.waitForBlockedAppend())
        let writer = try #require(writerBox.get())
        #expect(writer.appendedFrameCount == 0, "MainActor snapshot must still be zero while serial append is gated")

        coordinator.stopRecording()
        #expect(coordinator.state == .stopping)
        #expect(backend.cancelCount == 0)
        backend.releaseBlockedAppend()
        await coordinator.finishTask?.value

        #expect(coordinator.state == .finished)
        #expect(coordinator.lastSavedURL != nil)
        #expect(backend.appendedCount == 2)
        #expect(backend.cancelCount == 0)
        let savedURL = try #require(coordinator.lastSavedURL)
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
    }

    @Test("R1-06 zero-frame real writer Stop cancels partial and produces no destination file")
    func zeroFrameRealWriterStopCleansUpWithoutOutput() async throws {
        let fixture = try RecordingCoordinatorFixture()
        // Zero-frame Stop on a real writer also finishes cleanly without producing a destination file.
        let emptyBackend = GatedFirstAppendBackend()
        let zeroCoordinator = RecordingCoordinator(
            preferencesStore: fixture.preferencesStore,
            savePreferencesStore: fixture.savePreferencesStore,
            stagingDirectoryURL: fixture.stagingDirectory,
            isPermissionGrantedProvider: { true },
            sourceFactory: { _ in FakeScreenStreamSource() },
            writerFactory: { staging, _, config, callbacks in
                try? Data("empty".utf8).write(to: staging)
                return VideoAssetWriter(testingBackend: emptyBackend, callbacks: callbacks, fps: config.fps)
            },
            hudFactory: { FakeRecordingHUD() },
            automaticallySchedulesTimer: false
        )
        zeroCoordinator.start(request: fixture.makeRequest())
        await zeroCoordinator.startSourceTask?.value
        zeroCoordinator.stopRecording()
        #expect(zeroCoordinator.state == .stopping)
        await zeroCoordinator.finishTask?.value
        #expect(zeroCoordinator.state == .idle)
        #expect(emptyBackend.cancelCount >= 1)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: fixture.destinationDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        #expect(files.isEmpty)
    }

    @Test("R1-06 async writer whose flushed count lags queued appends saves on Stop instead of discarding")
    func laggingWriterSummaryDecidesSave() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = RecordingCoordinator(
            preferencesStore: fixture.preferencesStore,
            savePreferencesStore: fixture.savePreferencesStore,
            stagingDirectoryURL: fixture.stagingDirectory,
            isPermissionGrantedProvider: { true },
            sourceFactory: { _ in FakeScreenStreamSource() },
            writerFactory: { staging, _, _, callbacks in
                try? Data("lagging".utf8).write(to: staging)
                return QueuedOnlyWriter(callbacks: callbacks)
            },
            hudFactory: { FakeRecordingHUD() },
            automaticallySchedulesTimer: false
        )
        coordinator.start(request: fixture.makeRequest())
        await coordinator.startSourceTask?.value
        let source = try #require(coordinator.activeSource as? FakeScreenStreamSource)
        try source.emitFrame(status: .complete)
        try source.emitFrame(status: .complete)
        #expect(coordinator.activeWriter?.appendedFrameCount == 0)

        coordinator.stopRecording()
        await coordinator.finishTask?.value
        #expect(coordinator.state == .finished)
        #expect(coordinator.lastSavedURL != nil)
    }

    @Test("R1-07 failed replace leaves existing destination byte-identical and removes partial sibling")
    func atomicReplaceFailurePreservesDestination() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("R1AtomicReplace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("Recording.mp4")
        let staging = root.appendingPathComponent("Staging/\(UUID().uuidString).partial.mp4")
        try FileManager.default.createDirectory(
            at: staging.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("old".utf8).write(to: destination)
        try Data("brand-new-video-bytes".utf8).write(to: staging)

        var operations = RecordingFileLifecycle.liveMoveOperations()
        operations.moveItem = { _, _ in throw CocoaError(.fileWriteUnknown) }
        operations.copyItem = { _, partialSibling in
            // Simulate cross-volume copy failing after writing partial bytes to destination sibling.
            try Data("PARTIAL".utf8).write(to: partialSibling)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        #expect(throws: (any Error).self) {
            try RecordingFileLifecycle.moveStagedFile(
                from: staging,
                to: destination,
                replacingExisting: true,
                operations: operations
            )
        }
        #expect(try Data(contentsOf: destination) == Data("old".utf8))
        #expect(try Data(contentsOf: staging) == Data("brand-new-video-bytes".utf8))
        let destinationEntries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(Set(destinationEntries) == ["Recording.mp4", "Staging"])
    }

    @Test("R1-07 coordinator fileMover runs off MainActor while security scope remains active")
    func finalMoveOffMainActorKeepsScopeAlive() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let accessCounts = fixture.accessCounts
        let sawMainThread = R1RecBox<Bool?>(nil)
        let coordinator = RecordingCoordinator(
            preferencesStore: fixture.preferencesStore,
            savePreferencesStore: fixture.savePreferencesStore,
            stagingDirectoryURL: fixture.stagingDirectory,
            isPermissionGrantedProvider: { true },
            fileMover: { source, destination, _ in
                sawMainThread.update { value in value = Thread.isMainThread }
                try FileManager.default.moveItem(at: source, to: destination)
            },
            sourceFactory: { _ in FakeScreenStreamSource() },
            writerFactory: { staging, _, _, callbacks in
                try? Data("video".utf8).write(to: staging)
                return FakeVideoWriter(callbacks: callbacks)
            },
            hudFactory: { FakeRecordingHUD() },
            automaticallySchedulesTimer: false
        )
        coordinator.start(request: fixture.makeRequest())
        await coordinator.startSourceTask?.value
        let source = try #require(coordinator.activeSource as? FakeScreenStreamSource)
        try source.emitFrame(status: .complete)
        #expect(await drainMainActor { coordinator.state == .recording })
        coordinator.stopRecording()
        await coordinator.finishTask?.value

        #expect(sawMainThread.get() == false)
        #expect(accessCounts.started == 1 && accessCounts.stopped == 1)
        #expect(coordinator.state == .finished)
    }

    @Test("R1-08 timeline session end includes frame duration, fps 60 floor, and idle tail")
    func timelineEndUsesFPSAndLastAppendedDuration() throws {
        var timeline30 = RecordingTimeline(fps: 30)
        let t0 = CMTime(seconds: 0, preferredTimescale: 600)
        let tHalf = CMTime(seconds: 0.5, preferredTimescale: 600)
        _ = timeline30.evaluate(pts: t0, status: .complete)
        _ = timeline30.evaluate(pts: tHalf, status: .complete)
        let end30 = try #require(timeline30.sessionEndTime)
        #expect(end30.seconds > 0.5)
        #expect(abs(end30.seconds - (0.5 + 1.0 / 30.0)) < 0.001)

        var timeline60 = RecordingTimeline(fps: 60)
        _ = timeline60.evaluate(pts: t0, status: .complete)
        let singleEnd = timeline60.sessionEndTime?.seconds ?? 0
        #expect(singleEnd >= 1.0 / 60.0 - 0.0001)
        #expect(abs(singleEnd - 1.0 / 60.0) < 0.001)

        _ = timeline60.evaluate(pts: CMTime(seconds: 2.0, preferredTimescale: 600), status: .idle)
        #expect(abs((timeline60.sessionEndTime?.seconds ?? 0) - 2.0) < 0.0001)
    }

    @Test("R1-09 userDeclined with preflight permission true saves recorded frames and fires permission guidance once")
    func userDeclinedSavesFramesAndGuidesOnce() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = fixture.makeCoordinator()
        #expect(fixture.permissionGranted)
        coordinator.start(request: fixture.makeRequest())
        await coordinator.startSourceTask?.value
        let source = try #require(fixture.sources.first)
        try source.emitFrame(status: .complete)
        #expect(await drainMainActor { coordinator.state == .recording })

        let reason = ScreenRecordingStreamErrorMapper.interruptionReason(
            for: NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue),
            isPermissionGranted: true
        )
        #expect(reason == .permissionRevoked)
        source.emitStopped(reason)
        #expect(await drainMainActor { coordinator.state == .finished })
        await coordinator.finishTask?.value
        #expect(coordinator.state == .finished)
        #expect(fixture.permissionDeniedCount == 1)
        #expect(coordinator.lastSavedURL != nil)
        let files = try FileManager.default.contentsOfDirectory(
            at: fixture.destinationDirectory, includingPropertiesForKeys: nil
        )
        #expect(files.count == 1)
    }
}
