import CoreMedia
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct RecordingCoordinatorCoreTests {
    private func startRecordingSession(
        _ fixture: RecordingCoordinatorFixture,
        _ coordinator: RecordingCoordinator
    ) async throws {
        coordinator.start(request: fixture.makeRequest())
        await coordinator.startSourceTask?.value
        let source = try #require(fixture.sources.last)
        try source.emitFrame(pts: CMTime(value: 1, timescale: 1), status: .complete)
        #expect(await drainMainActor { coordinator.state == .recording })
    }

    private func stagedFiles(_ fixture: RecordingCoordinatorFixture) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: fixture.stagingDirectory, includingPropertiesForKeys: nil)) ??
            []
    }

    private func destinationFiles(_ fixture: RecordingCoordinatorFixture) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: fixture.destinationDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
    }

    @Test("Happy bookmark path shows HUD before start, transitions on first complete frame, and saves unique MP4")
    func happyPathBookmarkSave() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = fixture.makeCoordinator()
        #expect(coordinator.state == .idle)

        coordinator.start(request: fixture.makeRequest())
        #expect(coordinator.state == .preparing)
        let hud = try #require(fixture.huds.first)
        #expect(hud.showCount == 1 && hud.isShown)
        #expect(coordinator.activeHUD?.windowNumbers == hud.windowNumbers)

        await coordinator.startSourceTask?.value
        let source = try #require(fixture.sources.first)
        #expect(source.startCount == 1)
        let spec = try #require(fixture.specs.first)
        let expectedExclusions = Set([555, 9001, 9002] + hud.windowNumbers)
        #expect(Set(spec.excludedWindowNumbers) == expectedExclusions)
        #expect(spec.configuration.showsCursor)
        #expect(spec.makeStreamConfiguration().capturesAudio == false)

        try source.emitFrame(status: .idle)
        #expect(coordinator.state == .preparing, "idle frames must not start the recording session")
        try source.emitFrame(pts: CMTime(value: 1, timescale: 1), status: .complete)
        #expect(await drainMainActor { coordinator.state == .recording })

        coordinator.stopRecording()
        #expect(coordinator.state == .stopping)
        await coordinator.finishTask?.value
        #expect(coordinator.state == .finished)
        #expect(coordinator.activeHUD == nil)
        #expect(!hud.isShown && hud.dismissCount >= 1)
        let saved = try #require(coordinator.lastSavedURL)
        #expect(saved.deletingLastPathComponent().path == fixture.destinationDirectory.path)
        #expect(saved.pathExtension == "mp4")
        #expect(try Data(contentsOf: saved) == Data("partial-video".utf8))
        #expect(stagedFiles(fixture).isEmpty)
        #expect(fixture.accessCounts.started == fixture.accessCounts.stopped)
        #expect(fixture.accessCounts.started == 1)
    }

    @Test("Cancel from recording deletes staging partial, removes HUD, and never moves or saves")
    func cancelDeletesPartial() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = fixture.makeCoordinator()
        try await startRecordingSession(fixture, coordinator)
        let partial = try #require(coordinator.activeStagingURL)
        #expect(FileManager.default.fileExists(atPath: partial.path))

        coordinator.cancelRecording()
        #expect(coordinator.state == .idle)
        #expect(coordinator.activeHUD == nil)
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        #expect(destinationFiles(fixture).isEmpty)
        #expect(coordinator.lastSavedURL == nil)
        let writer = try #require(fixture.writers.first)
        #expect(writer.cancelCallCount >= 1)
        #expect(writer.finishCallCount == 0)
    }

    @Test("Stop during preparing cancels cleanly and rejects late source.start completion")
    func stopDuringPreparingLateCompletion() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let source = FakeScreenStreamSource()
        source.gatesStart = true

        let custom = RecordingCoordinator(
            preferencesStore: fixture.preferencesStore,
            savePreferencesStore: fixture.savePreferencesStore,
            stagingDirectoryURL: fixture.stagingDirectory,
            isPermissionGrantedProvider: { true },
            sourceFactory: { _ in source },
            writerFactory: { staging, _, _, callbacks in
                try? Data("bytes".utf8).write(to: staging)
                return FakeVideoWriter(callbacks: callbacks)
            },
            hudFactory: { FakeRecordingHUD() },
            automaticallySchedulesTimer: false
        )
        custom.onStatusMessage = { _ in }
        custom.start(request: fixture.makeRequest())
        #expect(await drainMainActor { source.startCount == 1 })
        #expect(custom.state == .preparing)

        custom.stopRecording()
        #expect(custom.state == .stopping)
        #expect(custom.activeHUD == nil)
        await custom.finishTask?.value
        #expect(custom.state == .idle)
        source.releaseGate()
        await custom.startSourceTask?.value
        #expect(custom.state == .idle)
        #expect(source.startCount == 1)
        #expect(source.stopCount >= 1)
        #expect(destinationFiles(fixture).isEmpty)
        #expect(stagedFiles(fixture).isEmpty)
    }

    @Test("Permission denial, insufficient disk, and degenerate selection abort before stream/writer creation")
    func preflightRejections() throws {
        let deniedFixture = try RecordingCoordinatorFixture()
        deniedFixture.permissionGranted = false
        let denied = deniedFixture.makeCoordinator()
        denied.start(request: deniedFixture.makeRequest())
        #expect(denied.state == .idle)
        #expect(deniedFixture.permissionDeniedCount == 1)
        #expect(deniedFixture.sourceFactoryCount == 0)
        #expect(deniedFixture.writerFactoryCount == 0)
        #expect(deniedFixture.huds.isEmpty)

        let diskFixture = try RecordingCoordinatorFixture()
        diskFixture.diskBox.disk = 100 * 1024 * 1024
        let lowDisk = diskFixture.makeCoordinator()
        lowDisk.start(request: diskFixture.makeRequest())
        #expect(lowDisk.state == .idle)
        #expect(diskFixture.sourceFactoryCount == 0)
        #expect(diskFixture.writerFactoryCount == 0)
        #expect(diskFixture.huds.isEmpty)
        #expect(diskFixture.errors == [L10n.tr("record.error.diskSpace")])
        #expect(stagedFiles(diskFixture).isEmpty)

        let tinyFixture = try RecordingCoordinatorFixture()
        let tiny = tinyFixture.makeCoordinator()
        tiny.start(request: tinyFixture.makeRequest(localRect: CGRect(x: 0, y: 0, width: 0.4, height: 50)))
        #expect(tiny.state == .idle)
        #expect(tinyFixture.writerFactoryCount == 0)
        #expect(tinyFixture.sourceFactoryCount == 0)
        #expect(tinyFixture.errors == [L10n.tr("record.error.selectionTooSmall")])

        tinyFixture.permissionGranted = true
        tinyFixture.scrollActive = true
        tiny.start(request: tinyFixture.makeRequest())
        #expect(tinyFixture.sourceFactoryCount == 0)
        #expect(tinyFixture.errors.last == L10n.tr("record.error.conflict"))
    }

    @Test("Repeated triggers while recording only surface HUD; stale callbacks from cancelled session are ignored")
    func repeatedTriggersAndStaleGeneration() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = fixture.makeCoordinator()
        try await startRecordingSession(fixture, coordinator)

        coordinator.start(request: fixture.makeRequest())
        coordinator.surfaceHUD()
        #expect(fixture.sourceFactoryCount == 1)
        #expect(fixture.sources.count == 1)
        let source = try #require(fixture.sources.first)
        #expect(source.startCount == 1)
        let firstHUD = try #require(fixture.huds.first)
        #expect(firstHUD.surfaceCount >= 1)
        #expect(coordinator.state == .recording)

        let staleHandlers = try #require(source.handlers)
        coordinator.cancelRecording()
        #expect(coordinator.state == .idle)
        try await startRecordingSession(fixture, coordinator)
        #expect(coordinator.machine.generation > 1)
        let newWriter = try #require(fixture.writers.last)
        let newCount = newWriter.appendedFrameCount

        staleHandlers.onStopped(.failed)
        let staleSample = try TestSampleBufferFactory.make()
        staleHandlers.onSampleBuffer(staleSample, .complete)
        for _ in 0 ..< 10 { await Task.yield() }
        #expect(coordinator.state == .recording)
        #expect(fixture.errors.isEmpty)
        #expect(newWriter.appendedFrameCount == newCount)
        #expect(coordinator.activeHUD?.windowNumbers == fixture.huds.last?.windowNumbers)
    }

    @Test("Budget warning at 80% fires once and duration/size hard limits auto-finish once on repeated ticks")
    func budgetWarningAndAutoFinish() async throws {
        let fixture = try RecordingCoordinatorFixture()
        fixture.budget = RecordingBudget(
            maxDuration: 100,
            maxFileBytes: 10_000_000,
            warningFraction: 0.8,
            minFreeDiskBytes: 500
        )
        fixture.diskBox.size = 1000
        let coordinator = fixture.makeCoordinator()
        try await startRecordingSession(fixture, coordinator)
        let hud = try #require(fixture.huds.first)
        #expect(coordinator.recordingStartedClock != nil)
        let startClock = coordinator.recordingStartedClock ?? 0

        fixture.now = startClock + 79
        coordinator.handleTimerTick()
        #expect(!hud.lastWarning)

        fixture.now = startClock + 80
        coordinator.handleTimerTick()
        coordinator.handleTimerTick()
        #expect(hud.lastWarning)
        #expect(fixture.statuses.filter { $0 == L10n.tr("record.status.budgetWarning") }.count == 1)

        fixture.now = startClock + 100
        coordinator.handleTimerTick()
        coordinator.handleTimerTick()
        #expect(coordinator.state == .stopping)
        await coordinator.finishTask?.value
        #expect(coordinator.state == .finished)
        #expect(fixture.writers.first?.finishCallCount == 1)
        coordinator.handleTimerTick()
        #expect(fixture.writers.first?.finishCallCount == 1)

        // Size hard limit independently auto-finishes once.
        let sizeFixture = try RecordingCoordinatorFixture()
        sizeFixture.budget = RecordingBudget(
            maxDuration: 1000,
            maxFileBytes: 5000,
            warningFraction: 0.8,
            minFreeDiskBytes: 500
        )
        sizeFixture.diskBox.size = 5000
        let sizeCoordinator = sizeFixture.makeCoordinator()
        try await startRecordingSession(sizeFixture, sizeCoordinator)
        sizeCoordinator.handleTimerTick()
        sizeCoordinator.handleTimerTick()
        #expect(sizeCoordinator.state == .stopping)
        await sizeCoordinator.finishTask?.value
        #expect(sizeCoordinator.state == .finished)
        #expect(sizeFixture.writers.first?.finishCallCount == 1)
    }
}
