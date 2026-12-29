import Foundation
@testable import PinSnap
import Testing
import UniformTypeIdentifiers

@MainActor
struct RecordingCoordinatorFailureAndSaveTests {
    private func startRecordingSession(
        _ fixture: RecordingCoordinatorFixture,
        _ coordinator: RecordingCoordinator
    ) async throws {
        coordinator.start(request: fixture.makeRequest())
        await coordinator.startSourceTask?.value
        let source = try #require(fixture.sources.last)
        try source.emitFrame(status: .complete)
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

    @Test("System Stop Sharing (-3821) gracefully saves when frames exist and cleanly cancels when zero frames")
    func systemStoppedStreamBranches() async throws {
        let withFrames = try RecordingCoordinatorFixture()
        let savingCoordinator = withFrames.makeCoordinator()
        try await startRecordingSession(withFrames, savingCoordinator)
        let source = try #require(withFrames.sources.first)
        source.emitStopped(.systemStoppedStream)
        #expect(await drainMainActor { savingCoordinator.state == .finished })
        await savingCoordinator.finishTask?.value
        #expect(savingCoordinator.state == .finished)
        #expect(savingCoordinator.activeHUD == nil)
        let savedName = try #require(savingCoordinator.lastSavedURL?.lastPathComponent)
        #expect(withFrames.statuses.contains(L10n.format("record.status.systemStoppedSaved", savedName)))
        #expect(destinationFiles(withFrames).count == 1)
        #expect(stagedFiles(withFrames).isEmpty)

        let zeroFrames = try RecordingCoordinatorFixture()
        let zeroCoordinator = zeroFrames.makeCoordinator()
        zeroCoordinator.start(request: zeroFrames.makeRequest())
        await zeroCoordinator.startSourceTask?.value
        let zeroSource = try #require(zeroFrames.sources.first)
        zeroSource.emitStopped(.systemStoppedStream)
        #expect(await drainMainActor { zeroCoordinator.state == .idle })
        #expect(zeroCoordinator.activeHUD == nil)
        #expect(stagedFiles(zeroFrames).isEmpty)
        #expect(destinationFiles(zeroFrames).isEmpty)
        #expect(zeroFrames.writers.first?.cancelCallCount ?? 0 >= 1)
    }

    @Test("Permission revocation, display disconnect, and writer failure apply finalize-if-frames vs clean discard")
    func interruptionPolicies() async throws {
        // Permission revoked with frames -> finalize + save and route permission guidance once.
        let permSave = try RecordingCoordinatorFixture()
        let permSaveCoord = permSave.makeCoordinator()
        try await startRecordingSession(permSave, permSaveCoord)
        try #require(permSave.sources.first).emitStopped(.permissionRevoked)
        #expect(await drainMainActor { permSaveCoord.state == .finished })
        await permSaveCoord.finishTask?.value
        #expect(permSaveCoord.state == .finished)
        #expect(permSave.permissionDeniedCount == 1)
        #expect(destinationFiles(permSave).count == 1)
        #expect(stagedFiles(permSave).isEmpty)

        // Display disconnected with zero frames -> partial deleted and interrupted, no output.
        let displayZero = try RecordingCoordinatorFixture()
        let displayZeroCoord = displayZero.makeCoordinator()
        displayZeroCoord.start(request: displayZero.makeRequest())
        await displayZeroCoord.startSourceTask?.value
        let zeroSource = try #require(displayZero.sources.first)
        zeroSource.emitStopped(.displayDisconnected)
        #expect(await drainMainActor { displayZeroCoord.state == .interrupted(.displayDisconnected) })
        #expect(displayZeroCoord.activeHUD == nil)
        #expect(stagedFiles(displayZero).isEmpty)
        #expect(destinationFiles(displayZero).isEmpty)

        // Display disconnected with frames -> finalize and save with warning status.
        let displayFrames = try RecordingCoordinatorFixture()
        let displayCoord = displayFrames.makeCoordinator()
        try await startRecordingSession(displayFrames, displayCoord)
        try #require(displayFrames.sources.first).emitStopped(.displayDisconnected)
        #expect(await drainMainActor { displayCoord.state == .finished })
        await displayCoord.finishTask?.value
        #expect(displayCoord.state == .finished)
        #expect(destinationFiles(displayFrames).count == 1)

        // Mid-recording writer failure -> cancel writer immediately, delete partial, clean HUD, no output.
        let writerFail = try RecordingCoordinatorFixture()
        let failCoord = writerFail.makeCoordinator()
        try await startRecordingSession(writerFail, failCoord)
        try #require(writerFail.writers.first).simulateFailure()
        #expect(await drainMainActor { failCoord.state == .interrupted(.writerFailed) })
        let failedWriter = try #require(writerFail.writers.first)
        #expect(failedWriter.cancelCallCount >= 1)
        #expect(failCoord.activeHUD == nil)
        #expect(stagedFiles(writerFail).isEmpty)
        #expect(destinationFiles(writerFail).isEmpty)
        #expect(writerFail.errors.last == L10n.tr("record.error.writerFailed"))
    }

    @Test("Bookmark collision naming produces -1/-2 suffixes without overwriting pre-existing files")
    func bookmarkCollisionNeverOverwrites() async throws {
        let fixture = try RecordingCoordinatorFixture()
        var prefs = fixture.savePreferencesStore.load()
        prefs.fileNameTemplate = "FixedClip"
        fixture.savePreferencesStore.save(prefs)

        let first = fixture.destinationDirectory.appendingPathComponent("FixedClip.mp4")
        let second = fixture.destinationDirectory.appendingPathComponent("FixedClip-1.mp4")
        try Data("original-0".utf8).write(to: first)
        try Data("original-1".utf8).write(to: second)

        let candidate = RecordingFileLifecycle.uniqueMP4URL(
            in: fixture.destinationDirectory,
            template: "FixedClip"
        )
        #expect(candidate?.lastPathComponent == "FixedClip-2.mp4")

        let coordinator = fixture.makeCoordinator()
        try await startRecordingSession(fixture, coordinator)
        coordinator.stopRecording()
        await coordinator.finishTask?.value
        #expect(coordinator.state == .finished)
        #expect(coordinator.lastSavedURL?.lastPathComponent == "FixedClip-2.mp4")
        #expect(try Data(contentsOf: first) == Data("original-0".utf8))
        #expect(try Data(contentsOf: second) == Data("original-1".utf8))
        #expect(try Data(contentsOf: fixture.destinationDirectory.appendingPathComponent("FixedClip-2.mp4")) ==
            Data("partial-video".utf8))
    }

    @Test("NSSavePanel destination uses exact returned MP4 URL and restores .accessory policy on success and cancel")
    func savePanelSuccessAndCancel() async throws {
        // Cancel panel path: restores simulated .accessory and deletes partial.
        let cancelFixture = try RecordingCoordinatorFixture(configureBookmark: false)
        let cancelCoord = cancelFixture.makeCoordinator()
        let cancelActivation = FakeSavePanelActivationController()
        cancelCoord.activationController = cancelActivation
        var cancelPanelSeen = false
        cancelCoord.panelRunner = { panel, completion in
            cancelPanelSeen = true
            #expect(panel.allowedContentTypes.contains(UTType.mpeg4Movie))
            #expect(panel.nameFieldStringValue.hasSuffix(".mp4"))
            #expect(panel.canCreateDirectories)
            completion(nil)
        }
        try await startRecordingSession(cancelFixture, cancelCoord)
        cancelCoord.stopRecording()
        await cancelCoord.finishTask?.value
        #expect(cancelPanelSeen)
        #expect(cancelActivation.activateCount == 1)
        #expect(cancelActivation.restoreCount == 1)
        #expect(cancelActivation.lastRestoredPreviousPolicy == .accessory)
        #expect(cancelActivation.simulatedPolicy == .accessory)
        #expect(cancelCoord.state == .idle)
        #expect(stagedFiles(cancelFixture).isEmpty)
        #expect(destinationFiles(cancelFixture).isEmpty)

        // Successful panel path moves to the exact URL returned by the panel.
        let saveFixture = try RecordingCoordinatorFixture(configureBookmark: false)
        let saveCoord = saveFixture.makeCoordinator()
        let saveActivation = FakeSavePanelActivationController()
        saveCoord.activationController = saveActivation
        let chosenURL = saveFixture.destinationDirectory.appendingPathComponent("ChosenName.mp4")
        saveCoord.panelRunner = { _, completion in completion(chosenURL) }
        try await startRecordingSession(saveFixture, saveCoord)
        saveCoord.stopRecording()
        await saveCoord.finishTask?.value
        #expect(saveCoord.state == .finished)
        #expect(saveCoord.lastSavedURL == chosenURL)
        #expect(try Data(contentsOf: chosenURL) == Data("partial-video".utf8))
        #expect(stagedFiles(saveFixture).isEmpty)
        #expect(saveActivation.simulatedPolicy == .accessory)
        #expect(saveActivation.restoreCount == 1)
    }

    @Test("Orphan cleanup removes only regular .partial.mp4 files inside the owned directory")
    func orphanPartialCleanupSafety() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapOrphanTests-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("Owned", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func file(_ name: String, in folder: URL) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            return url
        }
        let orphan = try file("stale.partial.mp4", in: dir)
        let keepMP4 = try file("real.mp4", in: dir)
        let keepText = try file("notes.txt", in: dir)
        let partialDir = dir.appendingPathComponent("folder.partial.mp4", isDirectory: true)
        try FileManager.default.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let nestedOrphan = try file("nested.partial.mp4", in: partialDir)
        let outside = try file("outside.partial.mp4", in: root)
        let target = try file("target.mp4", in: root)
        let symlink = dir.appendingPathComponent("link.partial.mp4")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: target)

        let removed = RecordingFileLifecycle.cleanOrphanPartials(in: dir)
        #expect(removed == 1)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: keepMP4.path))
        #expect(FileManager.default.fileExists(atPath: keepText.path))
        #expect(FileManager.default.fileExists(atPath: partialDir.path))
        #expect(FileManager.default.fileExists(atPath: nestedOrphan.path))
        #expect(FileManager.default.fileExists(atPath: outside.path))
        let resolvedLink = try? FileManager.default.destinationOfSymbolicLink(atPath: symlink.path)
        #expect(resolvedLink == target.path)
    }

    @Test("Quit handler finalizes via bookmark within bounded wait, never opens save panel at quit, and bounds hangs")
    func quitBoundedFinalizePolicies() throws {
        // 1) Authorized bookmark + immediate writer -> file moved and no partial left.
        let bookmarkFixture = try RecordingCoordinatorFixture()
        let bookmarkCoord = bookmarkFixture.makeCoordinator()
        bookmarkCoord.start(request: bookmarkFixture.makeRequest())
        try bookmarkFixture.writers.first?.append(
            sampleBuffer: TestSampleBufferFactory.make(),
            status: .complete
        )
        _ = bookmarkCoord.machine.markRecording(generation: bookmarkCoord.machine.generation)
        bookmarkCoord.handleApplicationTermination()
        #expect(bookmarkCoord.activeHUD == nil)
        #expect(stagedFiles(bookmarkFixture).isEmpty)
        #expect(destinationFiles(bookmarkFixture).count == 1)
        #expect(bookmarkFixture.accessCounts.started == bookmarkFixture.accessCounts.stopped)

        // 2) No bookmark + never-completing writer with bounded-wait stub -> returns without panel or hang.
        let noBookmark = try RecordingCoordinatorFixture(configureBookmark: false)
        noBookmark.writerMode = .never
        let noPanelCoord = noBookmark.makeCoordinator()
        noPanelCoord.panelRunner = { _, _ in Issue.record("Must not show panel during quit") }
        noPanelCoord.start(request: noBookmark.makeRequest())
        _ = noPanelCoord.machine.markRecording(generation: noPanelCoord.machine.generation)
        noPanelCoord.handleApplicationTermination()
        #expect(noPanelCoord.state == .idle)
        #expect(noPanelCoord.activeHUD == nil)
        #expect(stagedFiles(noBookmark).isEmpty)

        noBookmark.writerMode = .never
        let neverCoord = noBookmark.makeCoordinator()
        neverCoord.activationController = nil
        // Give neverCoord an authorized bookmark so it attempts the bounded writer finish path.
        noBookmark.defaults.set(Data("bm".utf8), forKey: "save.defaultDirectoryBookmark")
        neverCoord.start(request: noBookmark.makeRequest())
        neverCoord.semaphoreWaiter = { _, _ in false }
        neverCoord.handleApplicationTermination()
        #expect(neverCoord.activeHUD == nil)
        #expect(stagedFiles(noBookmark).isEmpty)
    }
}
