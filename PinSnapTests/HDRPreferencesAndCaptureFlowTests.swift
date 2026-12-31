import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct HDRPreferencesAndSettingsTests {
    @Test("hdrCaptureEnabled defaults false and persists roundtrip; resetAll restores default")
    func capturePreferenceDefaultsAndRoundtrip() throws {
        let suite = "PinSnapTests.HDRCapturePrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CapturePreferencesStore(defaults: defaults)
        #expect(store.load().hdrCaptureEnabled == false)

        var prefs = store.load()
        prefs.hdrCaptureEnabled = true
        store.save(prefs)
        #expect(CapturePreferencesStore(defaults: defaults).load().hdrCaptureEnabled == true)

        let reset = store.resetAll()
        #expect(!reset.hdrCaptureEnabled)
        #expect(!CapturePreferencesStore(defaults: defaults).load().hdrCaptureEnabled)
    }

    @Test("preferHDRHEIC defaults true and persists roundtrip through SavePreferencesStore")
    func savePreferenceDefaultsAndRoundtrip() throws {
        let suite = "PinSnapTests.HDRSavePrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SavePreferencesStore(defaults: defaults)
        #expect(store.load().preferHDRHEIC == true)

        var prefs = store.load()
        prefs.preferHDRHEIC = false
        store.save(prefs)
        #expect(!SavePreferencesStore(defaults: defaults).load().preferHDRHEIC)

        prefs.preferHDRHEIC = true
        store.save(prefs)
        #expect(SavePreferencesStore(defaults: defaults).load().preferHDRHEIC)
    }

    @Test("Settings window exposes HDR toggles, roundtrips snapshot, and gates enablement by OS/arch")
    func settingsWindowHDRTogglesAndSnapshot() throws {
        let suite = "PinSnapTests.HDRSettingsWin.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saveStore = SavePreferencesStore(defaults: defaults)
        var applied: AppSettingsSnapshot?
        let snapshot = AppSettingsSnapshot(
            shortcuts: [.capture: .defaultCapture],
            ignoredBundleIDs: [],
            copyAsFileEnabled: false,
            savePreferences: SavePreferences(preferHDRHEIC: true),
            hdrCaptureEnabled: true
        )
        let controller = ShortcutSettingsWindowController(
            snapshot: snapshot,
            launchAtLoginService: LaunchStub(),
            savePreferencesStore: saveStore,
            initialTab: .capturePin,
            onApply: { updated in
                applied = updated
                return true
            }
        )
        defer { controller.close() }
        let contentView = try #require(controller.window?.contentView)
        let hdrSwitch = try #require(findSwitch(titled: L10n.tr("settings.capturePin.hdrCapture"), in: contentView))
        #expect(hdrSwitch.isEnabled == HDRCaptureEligibility.isSystemSupported(
            osMajorVersion: HDRCaptureEligibility.currentOSMajorVersion,
            isAppleSilicon: HDRCaptureEligibility.currentIsAppleSilicon
        ))
        controller.selectTab(.save)
        let preferSwitch = try #require(findSwitch(
            titled: L10n.tr("settings.save.preferHDRHEIC"),
            in: contentView
        ))
        #expect(preferSwitch.state == .on)
        preferSwitch.performClick(nil)
        let saveButton = try #require(findButton(titled: L10n.tr("settings.button.save"), in: contentView))
        saveButton.performClick(nil)
        #expect(applied?.hdrCaptureEnabled == true)
        #expect(applied?.savePreferences.preferHDRHEIC == false)
    }

    private func findSwitch(titled title: String, in view: NSView) -> NSSwitch? {
        for subview in view.subviews {
            if let toggle = subview as? NSSwitch, toggle.accessibilityLabel() == title { return toggle }
            if let found = findSwitch(titled: title, in: subview) { return found }
        }
        return nil
    }

    private func findButton(titled title: String, in view: NSView) -> NSButton? {
        for subview in view.subviews {
            if let button = subview as? NSButton, button.title == title { return button }
            if let found = findButton(titled: title, in: subview) { return found }
        }
        return nil
    }
}

private final class LaunchStub: LaunchAtLoginProviding {
    var state: LaunchAtLoginState = .disabled
    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState { enabled ? .enabled : .disabled }
    func openLoginItemsSettings() {}
}

@MainActor
struct HDRCaptureFlowTests {
    private struct CaptureFlowFixture {
        let manager: CaptureManager
        let scripted: HDRScriptedCapture
        let capturePrefs: CapturePreferencesStore
        let pinManager: PinManager
        let board: NSPasteboard
    }

    private func makeFlowFixture() throws -> CaptureFlowFixture {
        let defaults = try #require(UserDefaults(suiteName: "PinSnapTests.HDRFlow.\(UUID().uuidString)"))
        let capturePrefs = CapturePreferencesStore(defaults: defaults)
        var prefs = capturePrefs.load()
        prefs.hdrCaptureEnabled = true
        capturePrefs.save(prefs)
        let sdr = try HDRTestFixtures.makeSDRImage(width: 200, height: 160, gray: 0.4)
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 200, height: 160, headroom: 2.5)
        let scripted = HDRScriptedCapture(
            sdrImage: sdr,
            frameResult: CapturedFrame(hdrImage: hdr, sdrImage: sdr, sourceHeadroom: 2.5)
        )
        let board = NSPasteboard(name: .init("PinSnapTests.HDRFlowBoard.\(UUID().uuidString)"))
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let manager = CaptureManager(
            permissionService: HDRTestPermission(),
            screenCaptureService: scripted,
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: pinManager,
            preferencesStore: capturePrefs
        )
        manager.ordersOverlayFront = false
        manager.hdrRuntimeEligibilityOverride = true
        manager.screenSnapshotProvider = {
            CaptureScreenSnapshot(frame: CGRect(x: -500, y: 100, width: 200, height: 160), scale: 1, displayID: 55)
        }
        return CaptureFlowFixture(
            manager: manager,
            scripted: scripted,
            capturePrefs: capturePrefs,
            pinManager: pinManager,
            board: board
        )
    }

    @Test("HDR-eligible capture uses captureFullFrame, SDR overlay, and Option B SDR pin")
    func captureFlowHDRPathAndOptionBPin() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeFlowFixture()
        defer { fixture.board.releaseGlobally() }
        let manager = fixture.manager
        manager.startCapture()
        await manager.captureTask?.value
        let session = try #require(manager.activeSession)
        #expect(await fixture.scripted.fullFrameCalls == 1)
        #expect(await fixture.scripted.fullScreenCalls == 0)
        #expect(session.image.bitsPerComponent == 8)
        #expect(session.hdrCaptureMode == .hdrRequested)
        #expect(session.capturedHDRFrames[55]?.hdrImage != nil)

        session.selectionView.selectionRect = CGRect(x: 10, y: 20, width: 40, height: 30)
        session.finish(reason: .pin)
        let pinItem = try #require(fixture.pinManager.items.last)
        if case let .image(pinImage) = pinItem.content {
            #expect(pinImage.bitsPerComponent == 8)
            #expect(pinImage.width == 40 && pinImage.height == 30)
        } else {
            Issue.record("Expected image pin content")
        }
    }

    @Test("Persisted toggle off or OS/hardware downgrade forces next capture to SDR path")
    func captureFlowToggleOffAndDowngrade() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeFlowFixture()
        defer { fixture.board.releaseGlobally() }
        let manager = fixture.manager
        var prefs = fixture.capturePrefs.load()
        prefs.hdrCaptureEnabled = false
        fixture.capturePrefs.save(prefs)
        manager.startCapture()
        await manager.captureTask?.value
        let sdrSession = try #require(manager.activeSession)
        #expect(await fixture.scripted.fullFrameCalls == 0)
        #expect(await fixture.scripted.fullScreenCalls == 1)
        #expect(sdrSession.hdrCaptureMode == .sdrOnly)
        sdrSession.finish(reason: .cancel)

        prefs.hdrCaptureEnabled = true
        fixture.capturePrefs.save(prefs)
        manager.hdrRuntimeEligibilityOverride = false
        manager.startCapture()
        await manager.captureTask?.value
        let downgraded = try #require(manager.activeSession)
        #expect(await fixture.scripted.fullScreenCalls == 2)
        #expect(downgraded.hdrCaptureMode == .sdrOnly)
        downgraded.finish(reason: .cancel)
    }

    @Test("Session copy export in HDR mode writes multi-type clipboard via background task")
    func sessionCopyExportsHDRMultiType() async throws {
        guard #available(macOS 15.0, *) else { return }
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: 120, height: 80, headroom: 2.5)
        let sdr = try HDRTestFixtures.makeSDRImage(width: 120, height: 80)
        let board = NSPasteboard(name: .init("PinSnapTests.HDRCopyFlow.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let manager = CaptureManager(
            permissionService: HDRTestPermission(),
            screenCaptureService: HDRScriptedCapture(sdrImage: sdr),
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: PinManager()
        )
        manager.ordersOverlayFront = false
        manager.presentSession(
            screenFrame: CGRect(x: 0, y: 0, width: 120, height: 80),
            image: sdr,
            windowCandidates: [],
            capturedHDRFrames: [3: CapturedFrame(hdrImage: hdr, sdrImage: sdr, sourceHeadroom: 2.5)],
            hdrCaptureMode: .hdrRequested
        )
        let session = try #require(manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 30)
        let error = manager.exportSelection(from: session, reason: .copy)
        #expect(error == nil)
        await manager.inlineCopyTask?.value
        #expect(board.pasteboardItems?.count == 1)
        let heicData = try #require(board.data(forType: NSPasteboard.PasteboardType("public.heic")))
        #expect(board.data(forType: .png) != nil)
        let source = try #require(CGImageSourceCreateWithData(heicData as CFData, nil))
        let heicImage = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(heicImage.width == 40 && heicImage.height == 30)
        #expect(HDRTestFixtures.hasISOAuxiliaryData(in: heicData))
        let snapshot = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        let croppedHDR = try snapshot.render(destination: .inlineCopy, targetFormat: .heic)
        #expect(abs(croppedHDR.image.contentHeadroom - 2.5) < 0.01)
        session.finish(reason: .cancel)
    }

    @Test("ScreenCapturing default captureFullFrame wraps SDR capture for legacy mocks")
    func legacyMockDefaultFrameMethod() async throws {
        struct LegacyMock: ScreenCapturing {
            let image: CGImage
            func captureFullScreen(
                displayID _: CGDirectDisplayID,
                pixelSize _: CGSize,
                excludingWindowNumbers _: [Int]
            ) async throws -> CGImage {
                image
            }
        }
        let sdr = try HDRTestFixtures.makeSDRImage(width: 20, height: 10)
        let frame = try await LegacyMock(image: sdr).captureFullFrame(
            displayID: 1,
            pixelSize: CGSize(width: 20, height: 10),
            excludingWindowNumbers: [],
            hdrPreset: .localDisplay
        )
        #expect(frame.hdrImage == nil)
        #expect(frame.sdrImage.width == 20)
        #expect(frame.sourceHeadroom == 1)
    }
}
