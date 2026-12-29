import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing
import UniformTypeIdentifiers

@MainActor
struct RoundOneHDRNoticeAndLayoutTests {
    @Test("R1-03 real copy flow emits localized downgrade notice via onStatusMessage and dedups until edit recovery")
    func managerExportDowngradeNoticeSurvivesOverlayCloseAndResetsOnEdit() throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeR1HDRFixture()
        defer { cleanupR1HDRFixture(fixture) }
        var statuses: [String] = []
        fixture.manager.onStatusMessage = { statuses.append($0) }
        let session = try #require(fixture.manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 30)
        session.selectionView.history.append(AnnotationItem(
            kind: .blur(rect: CGRect(x: 10, y: 10, width: 20, height: 20)),
            color: .red,
            lineWidth: 2
        ))

        // Two consecutive real exportSelection decisions with same reason emit only once.
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        let expectedNotice = L10n.tr("capture.hdr.downgrade.annotations")
        #expect(statuses == [expectedNotice])
        #expect(session.selectionView.hintText == nil)

        // Remove annotations (HDR eligible callback resets dedup), re-add -> notice fires again.
        session.selectionView.history.clear()
        session.selectionView.history.append(AnnotationItem(
            kind: .blur(rect: CGRect(x: 10, y: 10, width: 20, height: 20)),
            color: .red,
            lineWidth: 2
        ))
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        #expect(statuses == [expectedNotice, expectedNotice])

        // Real finish flow also emits via session-independent toast after edit transition resets dedup.
        session.selectionView.history.clear()
        session.selectionView.history.append(AnnotationItem(
            kind: .blur(rect: CGRect(x: 10, y: 10, width: 20, height: 20)),
            color: .red,
            lineWidth: 2
        ))
        statuses = []
        session.finish(reason: .copy)
        #expect(statuses == [expectedNotice])
        #expect(session.selectionView.hintText == nil)
    }

    @Test("R1-03 SavePanel switching to PNG surfaces format downgrade reason via callback, not hidden overlay")
    func panelFormatSwitchToPNGEmitsFormatNotice() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeR1HDRFixture()
        defer { cleanupR1HDRFixture(fixture) }
        var statuses: [String] = []
        fixture.manager.onStatusMessage = { statuses.append($0) }
        let session = try #require(fixture.manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 30)
        let targetURL = fixture.tempDirectory.appendingPathComponent("panel-output.png")

        fixture.manager.imageSaveService.panelRunner = { panel, completion in
            guard let popUp = findPopUp(in: panel.accessoryView) else {
                Issue.record("Missing format pop-up")
                completion(nil)
                return
            }
            popUp.selectItem(withTitle: "PNG")
            if let action = popUp.action { NSApp.sendAction(action, to: popUp.target, from: popUp) }
            completion(targetURL)
        }
        fixture.manager.handleSavePNG(from: session)
        await fixture.manager.savePNGTask?.value

        #expect(statuses.contains(L10n.tr("capture.hdr.downgrade.format")))
        #expect(session.selectionView.hintText != L10n.tr("capture.hdr.downgrade.format"))
        #expect(FileManager.default.fileExists(atPath: targetURL.path))
    }

    @Test("R1-05 cancelled queued quick saves leave slot cleanly and never write; queued renders complete before slot")
    func quickSaveSlotCancellationAndPreSlotRendering() async throws {
        let context = try makeR1QuickSlotService()
        let service = context.service
        defer {
            context.defaults.removePersistentDomain(forName: context.suite)
            try? FileManager.default.removeItem(at: context.directory)
        }

        let writeGate = R1Signal()
        let firstWriteStarted = R1Signal()
        let writeCount = R1LockBox(0)
        let renderCount = R1LockBox(0)
        service.quickSaveWriter = { _, _ in
            let current = writeCount.update { count -> Int in
                count += 1
                return count
            }
            if current == 1 {
                await firstWriteStarted.signal()
                await writeGate.wait()
            }
        }

        let image = try HDRTestFixtures.makeSDRImage(width: 16, height: 16)
        let first = Task { await service.quickSaveAsync(image) }
        await firstWriteStarted.wait()
        #expect(renderCount.get() == 0)

        var queued: [Task<QuickSaveResult, Never>] = []
        for _ in 0 ..< 6 {
            let task = Task {
                await service.quickSaveAsync(initialFormat: .png) { format in
                    renderCount.update { $0 += 1 }
                    return RenderedExportImage(image: image, format: format, isHDRPassthrough: false)
                }
            }
            queued.append(task)
        }
        #expect(await eventuallyAsync { renderCount.get() == 6 })

        queued[1].cancel()
        queued[3].cancel()
        let cancelled1 = await queued[1].value
        let cancelled3 = await queued[3].value
        if case .failed = cancelled1 {} else { Issue.record("Expected cancelled waiter to return failed") }
        if case .failed = cancelled3 {} else { Issue.record("Expected cancelled waiter to return failed") }
        #expect(writeCount.get() == 1)

        await writeGate.signal()
        _ = await first.value
        _ = await queued[0].value
        _ = await queued[2].value
        _ = await queued[4].value
        _ = await queued[5].value
        #expect(writeCount.get() == 5)
    }

    @Test("R1-10 active recording blocks startCapture, OCR capture, and recapture without touching capture service")
    func recordingActiveBlocksCaptureEntries() async throws {
        let sdr = try HDRTestFixtures.makeSDRImage(width: 100, height: 80)
        let scripted = HDRScriptedCapture(sdrImage: sdr)
        let board = NSPasteboard(name: .init("PinSnapTests.R1RecBlock.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let manager = CaptureManager(
            permissionService: HDRTestPermission(),
            screenCaptureService: scripted,
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: PinManager()
        )
        manager.screenSnapshotProvider = {
            CaptureScreenSnapshot(frame: CGRect(x: 0, y: 0, width: 100, height: 80), scale: 1, displayID: 1)
        }
        let blockedCount = R1LockBox(0)
        let statuses = R1LockBox<[String]>([])
        manager.isRecordingActiveProvider = { true }
        manager.onRecordingActiveCaptureBlocked = { blockedCount.update { $0 += 1 } }
        manager.onStatusMessage = { message in statuses.update { $0.append(message) } }

        manager.startCapture()
        manager.startCaptureForOCR()
        manager.recaptureLastRegion(action: .copy)
        #expect(manager.activeSession == nil)
        #expect(!manager.isCapturingTransition)
        #expect(await scripted.fullScreenCalls == 0)
        #expect(await scripted.fullFrameCalls == 0)
        #expect(blockedCount.get() == 3)
        #expect(statuses.get() == Array(repeating: L10n.tr("record.hint.alreadyRecording"), count: 3))

        // A healthy selection session is not torn down when Record is clicked during an active recording.
        manager.isRecordingActiveProvider = { false }
        manager.presentSession(
            screenFrame: CGRect(x: 0, y: 0, width: 100, height: 80),
            image: sdr,
            windowCandidates: []
        )
        let session = try #require(manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 30)
        let surfaceCount = R1LockBox(0)
        manager.isRecordingActiveProvider = { true }
        session.selectionView.isRecordingActiveProvider = { true }
        session.selectionView.onRecordingActiveCaptureBlocked = { surfaceCount.update { $0 += 1 } }
        session.handleRecordScreenTrigger()
        #expect(!session.isFinished)
        #expect(manager.activeSession === session)
        #expect(!session.overlayWindows.isEmpty)
        #expect(surfaceCount.get() == 1)
        session.finish(reason: .cancel)
    }

    @Test("R1-17 General and CapturePin settings tabs keep bottom controls reachable inside scroll containers")
    func settingsTabsBottomControlsReachable() throws {
        let suite = "PinSnapTests.R1Layout.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(
                shortcuts: [:], ignoredBundleIDs: [], copyAsFileEnabled: false,
                savePreferences: SavePreferences(preferHDRHEIC: true), mcpServerEnabled: true
            ),
            launchAtLoginService: R1LaunchStub(),
            savePreferencesStore: SavePreferencesStore(defaults: defaults),
            initialTab: .general,
            onApply: { _ in true }
        )
        defer { controller.close() }
        let contentView = try #require(controller.window?.contentView)

        controller.selectTab(.general)
        contentView.layoutSubtreeIfNeeded()
        let permissionButton = try #require(findButton(
            titled: L10n.tr("settings.mcp.checkPermission"), in: contentView
        ))
        try assertReachableInOuterScroll(permissionButton, in: contentView)

        controller.selectTab(.capturePin)
        contentView.layoutSubtreeIfNeeded()
        let textViews = findAll(contentView, of: NSTextView.self)
        let textView = try #require(textViews.first)
        try assertReachableInOuterScroll(textView, in: contentView)
    }

    private func findPopUp(in view: NSView?) -> NSPopUpButton? {
        guard let view else { return nil }
        if let popUp = view as? NSPopUpButton { return popUp }
        for subview in view.subviews {
            if let found = findPopUp(in: subview) { return found }
        }
        return nil
    }

    private func assertReachableInOuterScroll(_ control: NSView, in root: NSView) throws {
        var current = control.superview
        var scrollViews: [NSScrollView] = []
        while let view = current, view !== root {
            if let scroll = view as? NSScrollView { scrollViews.append(scroll) }
            current = view.superview
        }
        let outer = try #require(scrollViews.last)
        #expect(outer.hasVerticalScroller)
        #expect(!outer.hasHorizontalScroller)
        #expect(outer.bounds.width > 100 && outer.bounds.height > 100)
        control.scrollToVisible(control.bounds)
        outer.layoutSubtreeIfNeeded()
        let converted = control.convert(control.bounds, to: outer.contentView)
        #expect(converted.width > 0 && converted.height > 0)
        #expect(outer.contentView.bounds.intersects(converted))
        #expect(converted.minX >= outer.contentView.bounds.minX - 2)
        #expect(converted.maxX <= outer.contentView.bounds.maxX + 2)
        #expect(converted.minY >= outer.contentView.bounds.minY - 2)
        #expect(converted.maxY <= outer.contentView.bounds.maxY + 2)
    }

    private func findButton(titled title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        for subview in view.subviews {
            if let found = findButton(titled: title, in: subview) { return found }
        }
        return nil
    }

    private func findAll<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
        var result = (view as? T).map { [$0] } ?? []
        for subview in view.subviews { result += findAll(subview, of: type) }
        return result
    }
}

private final class R1LaunchStub: LaunchAtLoginProviding {
    var state: LaunchAtLoginState = .disabled
    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState { enabled ? .enabled : .disabled }
    func openLoginItemsSettings() {}
}
