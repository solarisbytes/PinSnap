import AppKit
import Carbon.HIToolbox
@testable import PinSnap
import Testing

@MainActor
struct RecordingUIIntegrationTests {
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

    @Test("Dedicated recording selector keeps selection after drag, adjusts it, and confirms from its own toolbar")
    func dedicatedRecordingSelectionInteraction() {
        let screen = RecordingSelectionScreen(
            displayID: 42,
            frame: CGRect(x: -1440, y: 100, width: 400, height: 300),
            visibleFrame: CGRect(x: -1440, y: 100, width: 400, height: 280),
            scale: 2,
            snapCandidates: [CGRect(x: 20, y: 20, width: 80, height: 60)]
        )
        let view = RecordingRegionOverlayView(screen: screen, hintText: "hint")
        var confirmed: [CGRect] = []
        view.onConfirm = { confirmed.append($0) }

        view.handleMouseDown(at: CGPoint(x: 40, y: 50))
        view.handleMouseDragged(to: CGPoint(x: 160, y: 110))
        view.handleMouseUp(at: CGPoint(x: 160, y: 110))
        #expect(view.selectionRect == CGRect(x: 40, y: 50, width: 120, height: 60) && !view.toolbar.isHidden)
        #expect(view.toolbar.frame.width > 0 && view.toolbar.frame.height > 0 && view.bounds
            .contains(view.toolbar.frame))
        #expect(confirmed.isEmpty)

        view.handleMouseDown(at: CGPoint(x: 100, y: 80))
        view.handleMouseDragged(to: CGPoint(x: 110, y: 90))
        view.handleMouseUp(at: CGPoint(x: 110, y: 90))
        #expect(view.selectionRect == CGRect(x: 50, y: 60, width: 120, height: 60))
        #expect(confirmed.isEmpty)

        view.handleMouseDown(at: CGPoint(x: 170, y: 120))
        view.handleMouseDragged(to: CGPoint(x: 190, y: 140))
        view.handleMouseUp(at: CGPoint(x: 190, y: 140))
        #expect(view.selectionRect == CGRect(x: 50, y: 60, width: 140, height: 80))
        #expect(confirmed.isEmpty)

        view.confirmSelection()
        #expect(confirmed == [CGRect(x: 50, y: 60, width: 140, height: 80)])
    }

    @Test("Recording selector supports window-click selection, ignores tiny drags, and builds request geometry")
    func dedicatedRecordingSelectorSnapAndGeometry() throws {
        let screen = RecordingSelectionScreen(
            displayID: 42,
            frame: CGRect(x: -1440, y: 100, width: 400, height: 300),
            visibleFrame: CGRect(x: -1440, y: 100, width: 400, height: 280),
            scale: 2,
            snapCandidates: [CGRect(x: 20, y: 20, width: 80, height: 60)]
        )
        let view = RecordingRegionOverlayView(screen: screen, hintText: "hint")
        var confirmed: [CGRect] = []
        view.onConfirm = { confirmed.append($0) }
        view.handleMouseDown(at: CGPoint(x: 30, y: 30))
        view.handleMouseUp(at: CGPoint(x: 30, y: 30))
        #expect(view.selectionRect == CGRect(x: 20, y: 20, width: 80, height: 60))
        #expect(!view.toolbar.isHidden)
        #expect(confirmed.isEmpty)
        view.confirmSelection()
        #expect(confirmed == [CGRect(x: 20, y: 20, width: 80, height: 60)])

        let tinyView = RecordingRegionOverlayView(screen: screen, hintText: "hint")
        var tinyConfirmed: [CGRect] = []
        tinyView.onConfirm = { tinyConfirmed.append($0) }
        tinyView.handleMouseDown(at: CGPoint(x: 10, y: 10))
        tinyView.handleMouseDragged(to: CGPoint(x: 11, y: 11))
        tinyView.handleMouseUp(at: CGPoint(x: 11, y: 11))
        #expect(tinyView.selectionRect == nil)
        #expect(tinyConfirmed.isEmpty)

        let request = try #require(RecordingSelectionRequestBuilder.makeRequest(
            screen: screen,
            localSelectionRect: CGRect(x: 40, y: 50, width: 120, height: 60),
            overlayWindowNumbers: [7]
        ))
        #expect(request.localSelectionRect == CGRect(x: 40, y: 50, width: 120, height: 60))
        #expect(request.globalSelectionRect == CGRect(x: -1400, y: 150, width: 120, height: 60))
        #expect(request.screenPixelSize == CGSize(width: 800, height: 600))
        #expect(request.overlayWindowNumbers == [7])
        #expect(RecordingSelectionRequestBuilder.makeRequest(
            screen: screen,
            localSelectionRect: CGRect(x: 40, y: 50, width: 0.25, height: 60),
            overlayWindowNumbers: []
        ) == nil)
    }

    @Test("Recording selector controller owns overlays, closes them on selection, and blocks screenshot capture")
    func recordingSelectorControllerLifecycle() throws {
        let screen = RecordingSelectionScreen(
            displayID: 77,
            frame: CGRect(x: 0, y: 0, width: 400, height: 300),
            visibleFrame: CGRect(x: 0, y: 25, width: 400, height: 275),
            scale: 2,
            snapCandidates: []
        )
        let controller = RecordingRegionSelectionController()
        controller.ordersWindowsFront = false
        controller.screenDescriptorsProvider = { [screen] }
        var received: [RecordScreenRequest] = []
        controller.onSelection = { received.append($0) }
        #expect(controller.beginSelection())
        #expect(controller.isSelecting)
        #expect(controller.overlayWindows.count == 1)
        let view = try #require(controller.overlayWindows.first?.contentView as? RecordingRegionOverlayView)
        view.handleMouseDown(at: CGPoint(x: 20, y: 30))
        view.handleMouseDragged(to: CGPoint(x: 120, y: 90))
        view.handleMouseUp(at: CGPoint(x: 120, y: 90))
        #expect(controller.isSelecting)
        #expect(received.isEmpty)
        view.confirmSelection()
        #expect(!controller.isSelecting)
        #expect(controller.overlayWindows.isEmpty)
        #expect(received.count == 1)
        #expect(received.first?.displayID == 77)
        #expect(received.first?.globalSelectionRect == CGRect(x: 20, y: 30, width: 100, height: 60))

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PinSnapTests.RecordBlock.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let manager = CaptureManager(
            permissionService: MockRecordPermission(),
            screenCaptureService: MockRecordCapture(),
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: PinManager()
        )
        manager.screenSnapshotProvider = {
            CaptureScreenSnapshot(frame: CGRect(x: 0, y: 0, width: 400, height: 300), scale: 2, displayID: 77)
        }
        var statuses: [String] = []
        manager.onStatusMessage = { statuses.append($0) }
        manager.isRecordingSelectionActiveProvider = { true }
        manager.startCapture()
        manager.recaptureLastRegion(action: .copy)
        #expect(manager.activeSession == nil)
        #expect(!manager.isCapturingTransition)
        #expect(statuses == Array(repeating: L10n.tr("record.hint.selectionActive"), count: 2))
    }

    @Test("Recording selector cancel closes all overlays and repeated begin keeps the existing selection")
    func recordingSelectorCancelAndReentry() {
        let screen = RecordingSelectionScreen(
            displayID: 78,
            frame: CGRect(x: 0, y: 0, width: 400, height: 300),
            visibleFrame: CGRect(x: 0, y: 25, width: 400, height: 275),
            scale: 2,
            snapCandidates: []
        )
        let controller = RecordingRegionSelectionController()
        controller.ordersWindowsFront = false
        controller.screenDescriptorsProvider = { [screen] }
        var received: [RecordScreenRequest] = []
        controller.onSelection = { received.append($0) }

        #expect(controller.beginSelection() && controller.overlayWindows.count == 1)
        let firstWindows = controller.overlayWindows
        #expect(controller.beginSelection())
        #expect(controller.overlayWindows.count == 1 && controller.overlayWindows.first === firstWindows.first)
        controller.surface()
        #expect(controller.isSelecting)
        controller.cancelSelection(restoreFocus: false)
        #expect(!controller.isSelecting && controller.overlayWindows.isEmpty)
        #expect(firstWindows.allSatisfy { !$0.isVisible })
        #expect(received.isEmpty)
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

    @Test("Menu bar shows Recording & Export submenu and contextual Stop Recording and dispatches callbacks")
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
        let recordingGroup = try #require(items.first { $0.title == L10n.tr("menu.recordingExport") })
        let recordingSubmenu = try #require(recordingGroup.submenu)
        let recordItem = try #require(recordingSubmenu.items.first { $0.title == L10n.tr("menu.recordScreen") })
        let stopItem = try #require(items.first { $0.title == L10n.tr("menu.stopRecording") })
        menu.update()
        recordingSubmenu.update()
        #expect(stopItem.isHidden && !stopItem.isEnabled)
        let cursorItem = try #require(recordingSubmenu.items.first { $0.title == L10n.tr("menu.recordCursor") })
        #expect(cursorItem.state == .on && cursorItem.isEnabled)

        recordingActive = true
        controller.refreshMenu()
        menu.update()
        recordingSubmenu.update()
        #expect(!stopItem.isHidden && stopItem.isEnabled)
        #expect(!cursorItem.isEnabled)

        showsCursor = false
        recordingActive = false
        controller.refreshMenu()
        recordingSubmenu.update()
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
