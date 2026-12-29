import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing

@MainActor
struct HDRQuickAndAutoSaveTests {
    private func makeSaveStore(
        defaults: UserDefaults,
        directory: URL,
        defaultFormat: ImageExportFormat,
        preferHDRHEIC: Bool,
        autoSave: Bool = false
    ) throws -> SavePreferencesStore {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = SavePreferencesStore(
            defaults: defaults,
            bookmarkCreator: { _ in Data([1, 2, 3]) },
            bookmarkResolver: { _ in (directory, false) },
            accessStarter: { _ in true },
            accessStopper: { _ in }
        )
        var prefs = store.load()
        prefs.defaultFormat = defaultFormat
        prefs.preferHDRHEIC = preferHDRHEIC
        prefs.autoSaveEnabled = autoSave
        store.save(prefs)
        defaults.set(Data([1, 2, 3]), forKey: "save.defaultDirectoryBookmark")
        return store
    }

    private func makeSessionSnapshot(preferHDRHEIC: Bool) throws -> CaptureExportSourceSnapshot {
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 200, height: 160, headroom: 2.5)
        let sdr = try HDRTestFixtures.makeSDRImage(width: 200, height: 160, gray: 0.45)
        let session = CaptureSession(
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 160),
            image: sdr,
            capturedHDRFrames: [7: CapturedFrame(hdrImage: hdr, sdrImage: sdr, sourceHeadroom: 2.5)],
            hdrCaptureMode: .hdrRequested
        )
        defer { session.finish(reason: .cancel) }
        session.selectionView.selectionRect = CGRect(x: 20, y: 20, width: 80, height: 60)
        return try #require(session.makeExportSourceSnapshot(preferHDRHEIC: preferHDRHEIC))
    }

    @Test("Quick save and auto save compute initial format first so extension and UTI always agree")
    func quickSaveAndAutoSaveExtensionsMatchContent() async throws {
        guard #available(macOS 15.0, *) else { return }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("HDRQuickSave-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let hdrSnapshot = try makeSessionSnapshot(preferHDRHEIC: true)
        let sdrPreferredSnapshot = try makeSessionSnapshot(preferHDRHEIC: false)
        let suite = "PinSnapTests.HDRQuick.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // defaultFormat = .png, preferHDRHEIC = true -> auto-save must choose HEIC by policy, not SDR PNG.
        let store = try makeSaveStore(
            defaults: defaults,
            directory: tempDir,
            defaultFormat: .png,
            preferHDRHEIC: true,
            autoSave: true
        )
        let service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
        let autoResult = await service.autoSaveIfEnabledAsync(source: hdrSnapshot, skip: false)
        guard case let .saved(autoURL)? = autoResult else {
            Issue.record("Expected auto-save to succeed, got \(String(describing: autoResult))")
            return
        }
        #expect(autoURL.pathExtension == "heic")
        #expect(HDRTestFixtures.sourceUTI(at: autoURL) == "public.heic")
        #expect(HDRTestFixtures.hasISOGainMap(at: autoURL))
        #expect(await service.autoSaveIfEnabledAsync(source: hdrSnapshot, skip: true) == nil)

        // preferHDRHEIC = false -> auto-save uses defaultFormat PNG -> PNG UTI and .png extension.
        let pngAutoResult = await service.autoSaveIfEnabledAsync(source: sdrPreferredSnapshot, skip: false)
        guard case let .saved(pngURL)? = pngAutoResult else {
            Issue.record("Expected PNG auto-save to succeed")
            return
        }
        #expect(pngURL.pathExtension == "png")
        #expect(HDRTestFixtures.sourceUTI(at: pngURL) == "public.png")

        // quickSave with explicit initialFormat from policy matches UTI as well.
        var prefs = store.load()
        prefs.defaultFormat = .jpeg
        prefs.preferHDRHEIC = true
        store.save(prefs)
        let initial = hdrSnapshot.initialSaveFormat(defaultFormat: prefs.defaultFormat)
        #expect(initial == .heic)
        let quickResult = await service.quickSaveAsync(initialFormat: initial) { format in
            try hdrSnapshot.render(destination: .quickSave, targetFormat: format)
        }
        guard case let .saved(quickURL) = quickResult else {
            Issue.record("Expected quick save to succeed")
            return
        }
        #expect(quickURL.pathExtension == "heic")
        #expect(HDRTestFixtures.sourceUTI(at: quickURL) == "public.heic")
    }
}
