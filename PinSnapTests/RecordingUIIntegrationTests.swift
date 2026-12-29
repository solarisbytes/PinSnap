import AppKit
import Carbon.HIToolbox
@testable import PinSnap
import Testing

@MainActor
struct RecordingUIIntegrationTests {
    private func makeTestImage(width: Int, height: Int) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    @Test("HUD placement, timer formatting, and real HUD/border window chrome invariants")
    func hudWindowsAndPlacement() throws {
        let region = CGRect(x: 100, y: 200, width: 600, height: 300)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 860)
        let size = CGSize(width: 236, height: 44)
        let below = RecordingHUDPlacement.hudFrame(size: size, regionGlobalRect: region, visibleFrame: visible)
        #expect(below.maxY < region.minY)
        #expect(visible.contains(below))
        #expect(RecordingHUDPlacement.hudFrame(
            size: size,
            regionGlobalRect: CGRect(x: 10, y: 820, width: 500, height: 30),
            visibleFrame: visible
        ).maxY <= visible.maxY)
        let tinyScreen = CGRect(x: -800, y: 100, width: 300, height: 120)
        let clamped = RecordingHUDPlacement.hudFrame(
            size: size,
            regionGlobalRect: CGRect(x: -700, y: 110, width: 280, height: 100),
            visibleFrame: tinyScreen
        )
        #expect(tinyScreen.contains(clamped))

        #expect(RecordingHUDPlacement.formatElapsed(0) == "00:00")
        #expect(RecordingHUDPlacement.formatElapsed(65.9) == "01:05")
        #expect(RecordingHUDPlacement.formatElapsed(3661) == "1:01:01")

        let controller = RecordingHUDController()
        controller.show(
            regionGlobalRect: CGRect(x: -1400, y: 100, width: 400, height: 200),
            visibleFrame: CGRect(x: -1440, y: 0, width: 1440, height: 860),
            onStop: {},
            onCancel: {}
        )
        controller.update(elapsed: 12, isWarning: true, isPreparing: false)

        let border = try #require(controller.borderWindow)
        let panel = try #require(controller.panel)
        for window in [border, panel] {
            #expect(window.sharingType == .none)
            #expect(window.isOpaque == false)
            #expect(window.backgroundColor == .clear)
            #expect(window.level == .floating)
            #expect(window.isReleasedWhenClosed == false)
            #expect(window.collectionBehavior.contains(.canJoinAllSpaces))
            #expect(window.collectionBehavior.contains(.fullScreenAuxiliary))
            #expect(window.isVisible)
        }
        #expect(border.ignoresMouseEvents)
        #expect(!panel.ignoresMouseEvents)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(border.frame == CGRect(x: -1400, y: 100, width: 400, height: 200))
        #expect(controller.windowNumbers.count == 2)

        controller.dismiss()
        #expect(controller.borderWindow == nil && controller.panel == nil)
        #expect(controller.windowNumbers.isEmpty)
        #expect(!border.isVisible && !panel.isVisible)
    }

    @Test(
        "Toolbar Record button hands off to recording without touching history, pins, or clipboard"
    )
    func toolbarAndCaptureManagerHandoff() throws {
        let toolbar = ToolbarView(frame: .zero)
        #expect(NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil) != nil)
        #expect(toolbar.recordButton.image != nil)
        #expect(toolbar.recordButton.tooltipText == L10n.tr("toolbar.record.tooltip"))
        var toolbarRecordCount = 0
        toolbar.onRecordScreen = { toolbarRecordCount += 1 }
        toolbar.recordScreenClicked()
        #expect(toolbarRecordCount == 1)
        toolbar.selectedTool = .select
        toolbar.layoutSubtreeIfNeeded()
        #expect(toolbar.fittingSize.width < 600)

        let image = try makeTestImage(width: 800, height: 600)
        let screenFrame = CGRect(x: -1440, y: 0, width: 400, height: 300)
        let history = CaptureHistoryStore()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PinSnapTests.RecordClipboard.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let pasteboardBefore = pasteboard.changeCount
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let manager = CaptureManager(
            permissionService: MockRecordPermission(),
            screenCaptureService: MockRecordCapture(),
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: pinManager,
            historyStore: history
        )
        manager.ordersOverlayFront = false
        manager.activeDisplayID = 77

        var received: [RecordScreenRequest] = []
        manager.onRecordScreenRequest = { received.append($0) }
        let session = CaptureSession(screenFrame: screenFrame, image: image, historyStore: history)
        manager.configureAndStartSession(session)
        session.selectionView.selectionRect = CGRect(x: 40, y: 50, width: 120, height: 60)
        #expect(session.selectionView.hasValidSelection)

        session.selectionView.toolbarView.recordScreenClicked()
        #expect(session.isFinished)
        #expect(manager.activeSession == nil)
        #expect(manager.hasActiveSession == false)
        #expect(received.count == 1)
        let request = try #require(received.first)
        #expect(request.displayID == 77)
        #expect(abs(request.localSelectionRect.minX - 40) < 0.001)
        #expect(abs(request.globalSelectionRect.minX - -1400) < 0.001)
        #expect(request.overlayWindowNumbers.contains(session.overlayWindows.first?.windowNumber ?? -1))
        #expect(history.isEmpty)
        #expect(pinManager.items.isEmpty)
        #expect(pasteboard.changeCount == pasteboardBefore)
        #expect(session.overlayWindows.allSatisfy { !$0.isVisible })
        session.selectionView.cleanup()
    }

    @Test("recordScreen hotkey uses carbonID 12, nil default, unique IDs, and Settings shortcut recorder mapping")
    func hotKeyAndSettingsMapping() throws {
        #expect(HotKeyAction.recordScreen.carbonID == 12)
        #expect(HotKeyAction.recordScreen.defaultShortcut == nil)
        #expect(HotKeyAction.recordScreen.title == L10n.tr("record.shortcut.title"))
        #expect(!HotKeyAction.recordScreen.title.isEmpty)
        let ids = HotKeyAction.allCases.map(\.carbonID)
        #expect(Set(ids).count == ids.count)
        #expect(HotKeyAction.from(carbonID: 12) == .recordScreen)

        let suite = "PinSnapTests.RecordHotKey.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        #expect(store.shortcut(for: .recordScreen) == nil)
        let combo = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_R), carbonModifiers: UInt32(cmdKey) | UInt32(shiftKey))
        #expect(combo.isValid)
        store.setShortcut(combo, for: .recordScreen)
        #expect(ShortcutStore(defaults: defaults).shortcut(for: .recordScreen) == combo)
        store.setShortcut(nil, for: .recordScreen)
        #expect(store.shortcut(for: .recordScreen) == nil)

        let tabView = SettingsShortcutsTabView(shortcuts: [.recordScreen: combo])
        #expect(tabView.currentShortcuts()[.recordScreen] == combo)
        #expect(!tabView.subviews.isEmpty)
    }

    @Test("Menu bar shows Record Screen and contextual Stop Recording and dispatches callbacks")
    func statusBarRecordingMenuItems() throws {
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        var recordingActive = false
        var showsCursor = true
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [:],
                permissionGranted: true,
                hasActiveSession: false,
                isRecordingActive: recordingActive,
                recordingShowsCursor: showsCursor
            )
        }
        controller.refreshMenu()
        let menu = try #require(controller.statusItem.menu)
        let items = menu.items
        let recordItem = try #require(items.first { $0.title == L10n.tr("menu.recordScreen") })
        let stopItem = try #require(items.first { $0.title == L10n.tr("menu.stopRecording") })
        #expect(stopItem.isHidden && !stopItem.isEnabled)
        let cursorItem = try #require(items.first { $0.title == L10n.tr("menu.recordCursor") })
        #expect(cursorItem.state == .on && cursorItem.isEnabled)

        recordingActive = true
        controller.refreshMenu()
        #expect(!stopItem.isHidden && stopItem.isEnabled)
        #expect(!cursorItem.isEnabled)

        showsCursor = false
        recordingActive = false
        controller.refreshMenu()
        #expect(cursorItem.state == .off && cursorItem.isEnabled)
        var cursorToggleCount = 0
        controller.onToggleRecordCursor = { cursorToggleCount += 1 }
        if let action = cursorItem.action {
            #expect(NSApp.sendAction(action, to: cursorItem.target, from: cursorItem))
        }
        #expect(cursorToggleCount == 1)
        recordingActive = true
        controller.refreshMenu()

        var recordCalls = 0
        var stopCalls = 0
        controller.onRecordScreen = { recordCalls += 1 }
        controller.onStopRecording = { stopCalls += 1 }
        if let action = recordItem.action { #expect(NSApp.sendAction(action, to: recordItem.target, from: recordItem)) }
        if let action = stopItem.action { #expect(NSApp.sendAction(action, to: stopItem.target, from: stopItem)) }
        #expect(recordCalls == 1 && stopCalls == 1)

        recordingActive = false
        controller.refreshMenu()
        #expect(stopItem.isHidden)
    }

    @Test("Global hotkey action while recording surfaces HUD only and never starts parallel recording or toggles stop")
    func appDelegateHotKeyEntryRouting() async throws {
        let fixture = try RecordingCoordinatorFixture()
        let coordinator = fixture.makeCoordinator()
        fixture.writerMode = .manual
        coordinator.panelRunner = { _, completion in completion(nil) }
        let appDelegate = AppDelegate()
        appDelegate.recordingCoordinator = coordinator

        coordinator.start(request: fixture.makeRequest())
        await coordinator.startSourceTask?.value
        let source = try #require(fixture.sources.first)
        try source.emitFrame()
        #expect(await drainMainActor { coordinator.state == .recording })

        appDelegate.handleHotKeyAction(.recordScreen)
        appDelegate.handleRecordScreenAction()
        let hud = try #require(fixture.huds.first)
        #expect(hud.surfaceCount == 2)
        #expect(source.startCount == 1)
        #expect(fixture.sources.count == 1)
        #expect(coordinator.state == .recording)
        #expect(appDelegate.captureManager.activeSession == nil)

        coordinator.cancelRecording()
        #expect(coordinator.state == .idle)
        #expect(coordinator.activeHUD == nil)
    }
}

@MainActor
private final class MockRecordPermission: ScreenCapturePermissionProviding {
    let isGranted = true
    func requestAccess() -> Bool { true }
    func openSystemSettings() -> Bool { true }
}

private struct MockRecordCapture: ScreenCapturing {
    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        throw ScreenCaptureError.displayNotFound
    }
}
