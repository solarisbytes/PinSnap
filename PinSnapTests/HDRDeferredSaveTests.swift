import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing

@MainActor
struct HDRDeferredSaveTests {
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

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let name = "PinSnapTests.HDRSave.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HDRDefSave-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSessionSnapshot(preferHDRHEIC: Bool = true) throws -> CaptureExportSourceSnapshot {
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

    private func switchPanelFormat(_ title: String, in panel: NSSavePanel) {
        guard let popUp = findPopUp(in: panel.accessoryView) else {
            Issue.record("Expected format accessory pop-up")
            return
        }
        popUp.selectItem(withTitle: title)
        #expect(popUp.titleOfSelectedItem == title)
        if let action = popUp.action {
            #expect(NSApp.sendAction(action, to: popUp.target, from: popUp))
        }
    }

    private func findPopUp(in view: NSView?) -> NSPopUpButton? {
        guard let view else { return nil }
        if let popUp = view as? NSPopUpButton { return popUp }
        for subview in view.subviews {
            if let found = findPopUp(in: subview) { return found }
        }
        return nil
    }

    private struct SaveTestContext {
        let store: SavePreferencesStore
        let tempDir: URL
        let defaults: UserDefaults
        let suite: String
    }

    private func makeTempContext(
        defaultFormat: ImageExportFormat,
        preferHDRHEIC: Bool,
        autoSave: Bool = false
    ) throws -> SaveTestContext {
        let tempDir = try makeTempDir()
        let (defaults, suite) = try makeIsolatedDefaults()
        let store = try makeSaveStore(
            defaults: defaults,
            directory: tempDir,
            defaultFormat: defaultFormat,
            preferHDRHEIC: preferHDRHEIC,
            autoSave: autoSave
        )
        return SaveTestContext(store: store, tempDir: tempDir, defaults: defaults, suite: suite)
    }

    @Test("Deferred SavePanel HEIC -> JPEG switch renders SDR JPEG")
    func deferredSwitchHEICToJPEG() async throws {
        guard #available(macOS 15.0, *) else { return }
        let context = try makeTempContext(defaultFormat: .png, preferHDRHEIC: true)
        let store = context.store
        let tempDir = context.tempDir
        let defaults = context.defaults
        let suite = context.suite
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suite)
        }
        let snapshot = try makeSessionSnapshot(preferHDRHEIC: true)
        let service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
        let jpegURL = tempDir.appendingPathComponent("switched.jpg")
        service.panelRunner = { panel, completion in
            #expect(panel.nameFieldStringValue.hasSuffix(".heic"))
            switchPanelFormat("JPEG", in: panel)
            completion(jpegURL)
        }
        let result = await service.saveDeferredWithPanelAsync(initialFormat: .heic) { format in
            try snapshot.render(destination: .savePanel, targetFormat: format)
        }
        guard case let .saved(savedURL) = result else {
            Issue.record("Expected JPEG save, got \(result)")
            return
        }
        #expect(savedURL == jpegURL && jpegURL.pathExtension == "jpg")
        #expect(HDRTestFixtures.sourceUTI(at: jpegURL) == "public.jpeg")
        let source = try #require(CGImageSourceCreateWithURL(jpegURL as CFURL, nil))
        let jpegImage = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(jpegImage.bitsPerComponent == 8)
        #expect(jpegImage.contentHeadroom <= 1.05)
    }

    @Test("Deferred SavePanel HEIC -> PNG switch renders SDR PNG; WebP target resolves SDR")
    func deferredSwitchHEICToPNGAndWebPRender() async throws {
        guard #available(macOS 15.0, *) else { return }
        let context = try makeTempContext(defaultFormat: .png, preferHDRHEIC: true)
        let store = context.store
        let tempDir = context.tempDir
        let defaults = context.defaults
        let suite = context.suite
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suite)
        }
        let snapshot = try makeSessionSnapshot(preferHDRHEIC: true)
        let service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
        let pngURL = tempDir.appendingPathComponent("switched.png")
        service.panelRunner = { panel, completion in
            switchPanelFormat("PNG", in: panel)
            completion(pngURL)
        }
        let result = await service.saveDeferredWithPanelAsync(initialFormat: .heic) { format in
            try snapshot.render(destination: .savePanel, targetFormat: format)
        }
        guard case .saved = result else {
            Issue.record("Expected PNG save, got \(result)")
            return
        }
        #expect(HDRTestFixtures.sourceUTI(at: pngURL) == "public.png")
        let webpRender = try snapshot.render(destination: .savePanel, targetFormat: .webp)
        #expect(!webpRender.isHDRPassthrough && webpRender.format == .webp)
        #expect(webpRender.image.bitsPerComponent == 8)
    }

    @Test("Deferred SavePanel initial PNG -> user switches to HEIC renders HDR gain-map HEIC")
    func deferredSwitchFromPNGToHEIC() async throws {
        guard #available(macOS 15.0, *) else { return }
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let snapshot = try makeSessionSnapshot(preferHDRHEIC: false)
        #expect(snapshot.hdrPassthroughEligible)
        let initial = snapshot.initialSaveFormat(defaultFormat: .png)
        #expect(initial == .png)
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try makeSaveStore(
            defaults: defaults,
            directory: tempDir,
            defaultFormat: .png,
            preferHDRHEIC: false
        )
        let service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
        let heicURL = tempDir.appendingPathComponent("switched.heic")
        service.panelRunner = { panel, completion in
            #expect(panel.nameFieldStringValue.hasSuffix(".png"))
            switchPanelFormat("HEIC", in: panel)
            completion(heicURL)
        }
        let result = await service.saveDeferredWithPanelAsync(initialFormat: initial) { format in
            try snapshot.render(destination: .savePanel, targetFormat: format)
        }
        guard case .saved = result else {
            Issue.record("Expected HEIC save, got \(result)")
            return
        }
        #expect(heicURL.pathExtension == "heic")
        #expect(HDRTestFixtures.sourceUTI(at: heicURL) == "public.heic")
        #expect(HDRTestFixtures.hasISOGainMap(at: heicURL))
    }

    @Test("Save cancel or failure keeps existing destination file bytes intact")
    func saveCancelAndFailurePreserveFileBytes() async throws {
        let context = try makeTempContext(defaultFormat: .heic, preferHDRHEIC: true)
        defer {
            try? FileManager.default.removeItem(at: context.tempDir)
            context.defaults.removePersistentDomain(forName: context.suite)
        }
        let snapshot = try makeSessionSnapshot(preferHDRHEIC: true)
        let existingURL = context.tempDir.appendingPathComponent("keep.png")
        let originalBytes = Data("irreplaceable-original".utf8)
        try originalBytes.write(to: existingURL)
        let service = ImageSaveService(defaults: context.defaults, savePreferencesStore: context.store)
        let activationStub = ActivationProbe()
        service.activationController = activationStub
        service.panelRunner = { _, completion in completion(nil) }
        let cancelResult = await service.saveDeferredWithPanelAsync(initialFormat: .heic) { format in
            try snapshot.render(destination: .savePanel, targetFormat: format)
        }
        guard case .cancelled = cancelResult else {
            Issue.record("Expected cancel result, got \(cancelResult)")
            return
        }
        #expect(try Data(contentsOf: existingURL) == originalBytes)
        #expect(activationStub.activateCount == 1)
        #expect(activationStub.restoreCount == 1)

        service.panelRunner = { _, completion in completion(existingURL) }
        let failResult = await service.saveDeferredWithPanelAsync(initialFormat: .heic) { _ -> RenderedExportImage in
            throw HDRTestError.simulatedFailure
        }
        if case .failed = failResult {} else {
            Issue.record("Expected failure result, got \(failResult)")
        }
        #expect(try Data(contentsOf: existingURL) == originalBytes)
    }

    @Test("CaptureManager production panel cancel restores active session and overlay state")
    func managerProductionSaveCancelKeepsSessionActive() async throws {
        let context = try makeTempContext(defaultFormat: .png, preferHDRHEIC: true)
        defer {
            try? FileManager.default.removeItem(at: context.tempDir)
            context.defaults.removePersistentDomain(forName: context.suite)
        }
        let board = NSPasteboard(name: .init("PinSnapTests.HDRSaveMgr.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let mgrSaveService = ImageSaveService(defaults: context.defaults, savePreferencesStore: context.store)
        mgrSaveService.panelRunner = { _, completion in completion(nil) }
        let sdr = try HDRTestFixtures.makeSDRImage(width: 200, height: 160)
        let manager = CaptureManager(
            permissionService: HDRTestPermission(),
            screenCaptureService: HDRScriptedCapture(sdrImage: sdr),
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: PinManager(),
            imageSaveService: mgrSaveService,
            preferencesStore: CapturePreferencesStore(defaults: context.defaults)
        )
        manager.ordersOverlayFront = false
        manager.presentSession(
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 160),
            image: sdr,
            windowCandidates: []
        )
        let session = try #require(manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 40)
        manager.handleSavePNG(from: session)
        await manager.savePNGTask?.value
        #expect(manager.activeSession === session)
        #expect(!session.isFinished)
        #expect(!session.isSaveInProgress)
        session.finish(reason: .cancel)
    }
}

extension HDRDeferredSaveTests {
    @Test("CaptureManager savePNGHandler and quickSaveHandler seams receive SDR fallback images")
    func managerHandlerSeamsReceiveSDR() async throws {
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 160, height: 120, headroom: 2.5)
        let sdr = try HDRTestFixtures.makeSDRImage(width: 160, height: 120)
        let suite = "PinSnapTests.HDRSeams.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard(name: .init("PinSnapTests.HDRSeams.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let manager = CaptureManager(
            permissionService: HDRTestPermission(),
            screenCaptureService: HDRScriptedCapture(sdrImage: sdr),
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: PinManager(),
            preferencesStore: CapturePreferencesStore(defaults: defaults)
        )
        manager.ordersOverlayFront = false
        manager.presentSession(
            screenFrame: CGRect(x: 0, y: 0, width: 160, height: 120),
            image: sdr,
            windowCandidates: [],
            capturedHDRFrames: [9: CapturedFrame(hdrImage: hdr, sdrImage: sdr, sourceHeadroom: 2.5)],
            hdrCaptureMode: .hdrRequested
        )
        let session = try #require(manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 30)
        var savedBPC: Int?
        manager.savePNGHandler = { (image: CGImage) in
            savedBPC = image.bitsPerComponent
            return .cancelled
        }
        manager.handleSavePNG(from: session)
        await manager.savePNGTask?.value
        #expect(savedBPC == 8)
        #expect(manager.activeSession === session)

        var quickBPC: Int?
        manager.quickSaveHandler = { (image: CGImage) in
            quickBPC = image.bitsPerComponent
            return .failed("cancelled")
        }
        manager.handleQuickSave(from: session)
        await manager.quickSaveTask?.value
        #expect(quickBPC == 8)
        session.finish(reason: .cancel)
    }
}

@MainActor
private final class ActivationProbe: SavePanelActivationControlling {
    var activateCount = 0
    var restoreCount = 0
    func activateForSavePanel() -> NSApplication.ActivationPolicy? {
        activateCount += 1
        return .accessory
    }

    func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?) {
        restoreCount += 1
        #expect(previousPolicy == .accessory)
    }
}
