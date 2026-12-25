import AppKit
import Carbon.HIToolbox
@testable import PinSnap
import Testing

@MainActor
private final class AuditPermissionStub: ScreenCapturePermissionProviding {
    var isGranted: Bool = true
    func requestAccess() -> Bool { true }
    func openSystemSettings() -> Bool { false }
}

private actor AuditCaptureStub: ScreenCapturing {
    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        guard let context = CGContext(
            data: nil,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 800,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return image
    }
}

private actor AuditAsyncGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }

    func wait() async {
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

@MainActor
struct WorkflowRegressionTests {
    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test(
        "Quick-save re-entry is blocked; cancelling the capture session cancels disk writes and discards late results"
    )
    func quickSaveReentryAndSessionCancellation() async throws {
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let manager = CaptureManager(
            permissionService: AuditPermissionStub(),
            screenCaptureService: AuditCaptureStub(),
            pasteboardService: PasteboardService(
                pasteboard: NSPasteboard(name: .init("PinSnapTests.QuickSave.\(UUID().uuidString)"))
            ),
            pinManager: pinManager
        )
        manager.ordersOverlayFront = false
        manager.screenSnapshotProvider = {
            CaptureScreenSnapshot(
                frame: CGRect(x: 0, y: 0, width: 800, height: 600),
                scale: 1,
                displayID: CGMainDisplayID()
            )
        }

        let gate = AuditAsyncGate()
        var handlerCalls = 0
        var statuses: [String] = []
        let targetURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("late-quick-\(UUID().uuidString).png")
        manager.onStatusMessage = { statuses.append($0) }
        manager.quickSaveHandler = { _ in
            handlerCalls += 1
            await gate.wait()
            return .saved(targetURL)
        }

        manager.startCapture()
        await waitUntil { manager.activeSession != nil }
        let session = try #require(manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 60, height: 40)

        session.selectionView.onQuickSave?()
        await waitUntil { handlerCalls == 1 }
        session.selectionView.onQuickSave?()
        #expect(handlerCalls == 1)
        #expect(session.isSaveInProgress)
        #expect(!session.finish(reason: .pin))

        let task = manager.quickSaveTask
        manager.cancelActiveSession()
        await gate.release()
        await task?.value

        #expect(manager.activeSession == nil)
        #expect(session.isFinished)
        #expect(manager.quickSaveTask == nil)
        #expect(!statuses.contains { $0.contains("late-quick") })
    }

    @Test("When a new optional hotkey fails to register, HotKeyManager fully rolls back to the original shortcut set")
    func hotKeyRollbackIncludesOptionalActions() {
        let manager = HotKeyManager()
        var registered: [HotKeyAction: HotKeyShortcut] = [:]
        manager.registerShortcutsOverride = { shortcuts in
            var failures: [String] = []
            for (action, shortcut) in shortcuts {
                if action == .reopenLastClosedPin {
                    failures.append(action.title)
                } else {
                    registered[action] = shortcut
                }
            }
            return failures
        }
        manager.unregisterHotKeysOverride = {
            registered.removeAll()
        }

        let original: [HotKeyAction: HotKeyShortcut] = [
            .capture: .defaultCapture,
            .pin: .defaultPin,
            .togglePinsVisibility: HotKeyShortcut(keyCode: UInt32(kVK_F9), carbonModifiers: 0)
        ]
        #expect(manager.update(shortcuts: original, rollbackOnFailure: true).isEmpty)
        #expect(registered == original)

        var proposed = original
        proposed[.reopenLastClosedPin] = HotKeyShortcut(keyCode: UInt32(kVK_F10), carbonModifiers: 0)
        let failures = manager.update(shortcuts: proposed, rollbackOnFailure: true)

        #expect(!failures.isEmpty)
        #expect(manager.lastUpdateRolledBackCleanly)
        #expect(registered == original)
    }

    @Test(
        "Thumbnails keep extreme aspect ratios, close history keeps click-through, closes do not duplicate"
    )
    func pinGeometryAndHistoryStateBoundaries() throws {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        defer { manager.closeAll(recordForReopen: false) }
        let image = try makeImage(width: 80, height: 40)

        let thinFrame = CGRect(x: 100, y: 100, width: 2000, height: 40)
        let thumb = PinGeometry.thumbnailFrame(from: thinFrame, visibleFrames: [])
        #expect(abs(thumb.width / thumb.height - thinFrame.width / thinFrame.height) < 0.01)

        let pin = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 80, height: 40))
        pin.isMouseTransparent = true
        manager.closePin(pin, recordForReopen: true)
        manager.closePin(pin, recordForReopen: true)
        #expect(manager.closedPinHistory.count == 1)

        manager.closeAll(recordForReopen: false)
        let transparentPin = manager.addPin(image: image, frame: CGRect(x: 100, y: 100, width: 80, height: 40))
        transparentPin.isMouseTransparent = true
        manager.closeAll(recordForReopen: true)
        let reopened = try #require(manager.reopenLastClosedPin())
        #expect(reopened.window.ignoresMouseEvents)
        #expect(manager.mouseTransparentCount == 1)

        let normalPin = manager.addPin(image: image, frame: CGRect(x: 300, y: 100, width: 80, height: 40))
        if let shiftSpace = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift],
            timestamp: 0,
            windowNumber: normalPin.window.windowNumber,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ) {
            normalPin.window.keyDown(with: shiftSpace)
        }
        #expect(manager.activeAnnotationSession == nil)
    }

    @Test(
        "Re-annotation focuses canvas by default; ⌘Z in text editing routes to text undo, not canvas undo"
    )
    func annotationFocusAndTextUndoRouting() throws {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        defer { manager.closeAll(recordForReopen: false) }
        let pin = try manager.addPin(
            image: makeImage(width: 80, height: 40),
            frame: CGRect(x: 100, y: 100, width: 80, height: 40)
        )

        #expect(manager.beginAnnotation(for: pin))
        let session = try #require(manager.activeAnnotationSession)
        #expect(pin.window.firstResponder === session.canvasView)

        session.canvasView.beginTextInput(at: CGPoint(x: 10, y: 10))
        pin.window.makeFirstResponder(session.canvasView.activeTextField)
        let editor = try #require(pin.window.firstResponder as? NSTextView)
        final class UndoFlag {
            var count = 0
        }
        let flag = UndoFlag()
        let token = NSObject()
        let undoManager = try #require(editor.undoManager)
        undoManager.registerUndo(withTarget: token) { _ in flag.count += 1 }

        let cmdZ = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: pin.window.windowNumber,
            context: nil,
            characters: "z",
            charactersIgnoringModifiers: "z",
            isARepeat: false,
            keyCode: 6
        ))
        #expect(pin.window.performKeyEquivalent(with: cmdZ))
        #expect(flag.count == 1)
    }

    @Test(
        "Hidden hint overlays add no excluded window numbers; directory selection does not rewrite auth before save"
    )
    func hiddenToastAndStagedDirectoryBookmark() throws {
        let statusBar = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(statusBar.statusItem) }
        #expect(statusBar.toastWindowNumber == nil)

        let suiteName = "PinSnapTests.StagedDir.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let dirA = FileManager.default.temporaryDirectory.appendingPathComponent("dir-a-\(UUID().uuidString)")
        let dirB = FileManager.default.temporaryDirectory.appendingPathComponent("dir-b-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let store = SavePreferencesStore(defaults: defaults)
        try store.saveDefaultDirectoryBookmark(for: dirA)
        let originalBookmark = defaults.data(forKey: "save.defaultDirectoryBookmark")

        var appliedSnapshot: AppSettingsSnapshot?
        let controller = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(shortcuts: [:], ignoredBundleIDs: [], copyAsFileEnabled: false),
            savePreferencesStore: store,
            initialTab: .save,
            onApply: { snapshot in
                appliedSnapshot = snapshot
                return false
            }
        )
        controller.saveTabView.directoryPicker = { dirB }
        controller.selectTab(.save)
        let content = controller.saveTabView
        content.layoutSubtreeIfNeeded()

        let chooseButton = try #require(findButton(title: L10n.tr("settings.save.chooseDirectory"), in: content))
        chooseButton.performClick(nil)
        #expect(defaults.data(forKey: "save.defaultDirectoryBookmark") == originalBookmark)
        #expect(store.load().defaultDirectoryDisplayPath == dirA.path)

        let saveButton = try #require(findButton(
            title: L10n.tr("settings.button.save"),
            in: controller.window?.contentView
        ))
        saveButton.performClick(nil)
        #expect(appliedSnapshot?.defaultDirectoryChange == .set(dirB))
        #expect(defaults.data(forKey: "save.defaultDirectoryBookmark") == originalBookmark)

        controller.close()
    }

    private func findButton(title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title { return button }
        for subview in view.subviews {
            if let found = findButton(title: title, in: subview) { return found }
        }
        return nil
    }
}
