import AppKit
import Foundation
@testable import PinSnap
import Testing
import UniformTypeIdentifiers

@MainActor
struct RoundTwoHDRPreferenceTests {
    @Test("CR2-02 selection style persistence and style reset preserve HDR opt-in; Settings resetAll clears it")
    func stylePersistencePreservesHDRPreference() throws {
        let suite = "PinSnapTests.CR2HDRPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CapturePreferencesStore(defaults: defaults)
        var initial = CapturePreferences.default
        initial.hdrCaptureEnabled = true
        store.save(initial)

        let image = try HDRTestFixtures.makeSDRImage(width: 80, height: 60)
        let view = SelectionView(
            image: image,
            screenSize: CGSize(width: 80, height: 60),
            preferencesStore: store
        )
        #expect(view.preferencesStore != nil)
        view.toggleSizeUnit()
        #expect(store.load().hdrCaptureEnabled)
        view.cycleColorFormat()
        #expect(store.load().hdrCaptureEnabled)
        view.activeExportStyle = .cardPreset
        view.persistCurrentPreferences()
        #expect(store.load().hdrCaptureEnabled)
        _ = view.currentPreferences()
        view.resetStylePreferences()
        #expect(store.load().hdrCaptureEnabled)
        #expect(view.activeColorFormat == store.load().colorFormat)

        let resetAll = store.resetAll()
        #expect(!resetAll.hdrCaptureEnabled)
        #expect(!store.load().hdrCaptureEnabled)
    }
}

@MainActor
struct RoundTwoClipboardSupersessionTests {
    @Test("CR2-03 newer HDR inline copy supersedes older gated snapshot fileCopy cross-family")
    func newerInlineSupersedesOlderFileCopy() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeR1HDRFixture()
        defer { cleanupR1HDRFixture(fixture) }
        fixture.manager.pinManager.ordersWindowsFront = false
        let session = try #require(fixture.manager.activeSession)
        let snapshot = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        let gate = R1SemaphoreGate()
        fixture.manager.fileCopySnapshotRenderer = { snap, format in
            gate.markStarted()
            gate.waitUntilReleased()
            return try snap.render(destination: .fileCopy, targetFormat: format)
        }
        fixture.manager.copyImageAsFileAsync(snapshot: snapshot, successMessage: "old-file")
        #expect(await eventuallyAsync { gate.hasStarted() })

        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        gate.release()
        await fixture.manager.inlineCopyTask?.value
        #expect(await waitForR1MainActor { fixture.manager.fileCopyTasks.isEmpty })

        let heicType = NSPasteboard.PasteboardType(UTType.heic.identifier)
        #expect(fixture.board.data(forType: heicType) != nil)
        #expect(fixture.board.data(forType: .png) != nil)
        let urls = (fixture.board.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        #expect(urls.isEmpty)
    }

    @Test("CR2-03 newer fileCopy supersedes older gated HDR inline copy in reverse order")
    func newerFileCopySupersedesOlderInline() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeR1HDRFixture()
        defer { cleanupR1HDRFixture(fixture) }
        let session = try #require(fixture.manager.activeSession)
        let snapshot = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        let gate = R1SemaphoreGate()
        fixture.manager.hdrInlineHEICEncoder = { image in
            gate.markStarted()
            gate.waitUntilReleased()
            return try ImageExportEncoder.encodeHDRHEIC(image)
        }
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        #expect(await eventuallyAsync { gate.hasStarted() })

        fixture.manager.copyImageAsFileAsync(snapshot: snapshot, successMessage: "new-file")
        gate.release()
        await fixture.manager.inlineCopyTask?.value
        #expect(await waitForR1MainActor {
            fixture.manager.fileCopyTasks.isEmpty && fixture.board.pasteboardItems?.isEmpty == false
        })

        let heicType = NSPasteboard.PasteboardType(UTType.heic.identifier)
        let urls = (fixture.board.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        #expect(!urls.isEmpty)
        #expect(fixture.board.data(forType: heicType) == nil)
    }
}

@MainActor
struct RoundTwoPinHintAndTempPermissionTests {
    @Test("CR2-04 HDR-eligible pin emits canonical SDR hint once; SDR pin emits none")
    func pinDowngradeNoticeEligibilityAndDeduplication() throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeR1HDRFixture()
        fixture.manager.pinManager.ordersWindowsFront = false
        defer {
            for item in fixture.manager.pinManager.items { item.window.close() }
            cleanupR1HDRFixture(fixture)
        }
        var statuses: [String] = []
        fixture.manager.onStatusMessage = { statuses.append($0) }
        let session = try #require(fixture.manager.activeSession)
        let pinHint = L10n.tr("capture.hdr.downgrade.pin")

        #expect(fixture.manager.exportSelection(from: session, reason: .pin) == nil)
        #expect(statuses.filter { $0 == pinHint }.count == 1)
        #expect(fixture.manager.pinManager.items.last?.content.isSDRImage == true)

        #expect(fixture.manager.exportSelection(from: session, reason: .pin) == nil)
        #expect(statuses.filter { $0 == pinHint }.count == 1)

        let sdrImage = try HDRTestFixtures.makeSDRImage(width: 120, height: 80)
        let sdrSession = CaptureSession(
            screenFrame: CGRect(x: 0, y: 0, width: 120, height: 80),
            image: sdrImage
        )
        sdrSession.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 30, height: 20)
        #expect(fixture.manager.exportSelection(from: sdrSession, reason: .pin) == nil)
        #expect(statuses.filter { $0 == pinHint }.count == 1)
        sdrSession.finish(reason: .cancel)
    }

    @Test("CR2-05 TempScreenshotFileStore tightens pre-existing 0755 directory to 0700")
    func preexistingDirectoryPermissionsTightened() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CR2TempPerm-\(UUID().uuidString)", isDirectory: true)
        let store = TempScreenshotFileStore(directoryURL: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let before = try #require(
            try (fileManager.attributesOfItem(atPath: root.path))[.posixPermissions] as? NSNumber
        )
        #expect(before.intValue == 0o755)

        let image = try HDRTestFixtures.makeSDRImage(width: 16, height: 16)
        let written = store.writeTemporary(image, format: .png)
        #expect(written != nil)
        let after = try #require(
            try (fileManager.attributesOfItem(atPath: root.path))[.posixPermissions] as? NSNumber
        )
        #expect(after.intValue == 0o700)
    }
}

private extension PinContent {
    var isSDRImage: Bool {
        if case let .image(image) = self { return image.bitsPerComponent == 8 }
        return false
    }
}
