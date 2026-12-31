import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PinSnap
import Testing

@MainActor
private final class ShortcutTestLaunchAtLogin: LaunchAtLoginProviding {
    var state: LaunchAtLoginState { .disabled }
    func setEnabled(_: Bool) throws -> LaunchAtLoginState { .disabled }
    func openLoginItemsSettings() {}
}

struct ShortcutStoreTests {
    @Test("Default shortcuts are F1 capture and F3 pin and support persistent read/write")
    func defaultsAndPersistence() throws {
        let suiteName = "PinSnapTests.ShortcutStore.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ShortcutStore(defaults: defaults)
        #expect(store.captureShortcut == .defaultCapture)
        #expect(store.pinShortcut == .defaultPin)
        #expect(store.captureShortcut.keyCode == UInt32(kVK_F1))
        #expect(store.pinShortcut.keyCode == UInt32(kVK_F3))

        let customCapture = HotKeyShortcut(keyCode: UInt32(kVK_F6), carbonModifiers: 0)
        let customPin = HotKeyShortcut(keyCode: UInt32(kVK_F8), carbonModifiers: UInt32(cmdKey))
        store.captureShortcut = customCapture
        store.pinShortcut = customPin

        let reloaded = ShortcutStore(defaults: defaults)
        #expect(reloaded.captureShortcut == customCapture)
        #expect(reloaded.pinShortcut == customPin)
        #expect(!ShortcutStore.areDistinct(customCapture, customCapture))
        #expect(ShortcutStore.areDistinct(customCapture, customPin))
        #expect(HotKeyShortcut.defaultCapture.displayString == "F1")
    }

    @Test("Shortcut formatting, modifier conversion, and validity checks are correct")
    func modifierCombinationFormattingAndValidation() {
        let allMods = HotKeyShortcut.carbonModifiers(from: [.control, .option, .shift, .command])
        let combo = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: allMods)
        #expect(combo.displayString == "⌃⌥⇧⌘A")
        #expect(combo.isValid)

        let cmdShift1 = HotKeyShortcut(
            keyCode: UInt32(kVK_ANSI_1),
            carbonModifiers: HotKeyShortcut.carbonModifiers(from: [.command, .shift])
        )
        #expect(cmdShift1.displayString == "⇧⌘1")
        #expect(cmdShift1.isValid)

        let bareF1 = HotKeyShortcut(keyCode: UInt32(kVK_F1), carbonModifiers: 0)
        #expect(bareF1.isValid)

        let bareA = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: 0)
        #expect(!bareA.isValid)

        let shiftOnlyA = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(shiftKey))
        #expect(!shiftOnlyA.isValid)

        let bareSpace = HotKeyShortcut(keyCode: UInt32(kVK_Space), carbonModifiers: 0)
        #expect(!bareSpace.isValid)
        #expect(
            HotKeyShortcut(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(cmdKey)).displayString
                == "⌘" + L10n.tr("shortcut.key.space")
        )
    }

    @Test("Corrupt negative or out-of-range UserDefaults values safely fall back to default shortcuts")
    func corruptedDefaultsFallbackSafely() throws {
        let suiteName = "PinSnapTests.ShortcutStore.Corrupt.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(-1, forKey: "shortcut.capture.keyCode")
        defaults.set(0, forKey: "shortcut.capture.modifiers")
        defaults.set(Int(UInt32.max) + 10, forKey: "shortcut.pin.keyCode")
        defaults.set(0, forKey: "shortcut.pin.modifiers")

        let store = ShortcutStore(defaults: defaults)
        #expect(store.captureShortcut == .defaultCapture)
        #expect(store.pinShortcut == .defaultPin)
        #expect(store.allShortcuts[.capture] == .defaultCapture)
        #expect(store.allShortcuts[.pin] == .defaultPin)

        // Bare letters and out-of-range modifier bits should also fall back to default shortcuts
        defaults.set(kVK_ANSI_A, forKey: "shortcut.capture.keyCode")
        defaults.set(0, forKey: "shortcut.capture.modifiers")
        defaults.set(kVK_F5, forKey: "shortcut.pin.keyCode")
        defaults.set(0x8000_0000, forKey: "shortcut.pin.modifiers")
        #expect(store.captureShortcut == .defaultCapture)
        #expect(store.pinShortcut == .defaultPin)
    }

    @MainActor
    @Test("After the shortcut settings window closes, calling again still triggers onClose and keeps save callbacks")
    func settingsControllerCloseAndSaveLifecycle() throws {
        struct AppliedSettings {
            let shortcuts: [HotKeyAction: HotKeyShortcut]
            let ignored: [String]
            let copyAsFile: Bool
            let autoCheckUpdatesEnabled: Bool
        }
        var closeCount = 0
        var applied: AppliedSettings?
        let suiteName = "PinSnapTests.ShortcutWindow.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let controller = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(
                shortcuts: [.capture: .defaultCapture, .pin: .defaultPin],
                ignoredBundleIDs: ["com.example.Game"],
                copyAsFileEnabled: false
            ),
            launchAtLoginService: ShortcutTestLaunchAtLogin(),
            savePreferencesStore: SavePreferencesStore(defaults: defaults),
            initialTab: .shortcuts,
            onApply: { snapshot in
                applied = AppliedSettings(
                    shortcuts: snapshot.shortcuts,
                    ignored: snapshot.ignoredBundleIDs,
                    copyAsFile: snapshot.copyAsFileEnabled,
                    autoCheckUpdatesEnabled: snapshot.autoCheckUpdatesEnabled
                )
                return true
            }
        )
        controller.onClose = { closeCount += 1 }
        controller.window?.close()
        #expect(closeCount == 1)

        let updatedCapture = HotKeyShortcut(keyCode: UInt32(kVK_F5), carbonModifiers: 0)
        controller.reload(snapshot: AppSettingsSnapshot(
            shortcuts: [.capture: updatedCapture, .pin: .defaultPin],
            ignoredBundleIDs: ["com.example.Blender"],
            copyAsFileEnabled: true
        ))
        #expect(controller.shortcutsTabView.currentShortcuts()[.capture] == updatedCapture
            && controller.shortcutsTabView.ignoredBundleIDs == ["com.example.blender"])

        controller.selectTab(.general)
        let contentView = try #require(controller.window?.contentView)
        let updateSwitch = try #require(findSwitch(
            titled: L10n.tr("settings.general.autoCheckUpdates"), in: contentView
        ))
        updateSwitch.performClick(nil)
        #expect(applied?.shortcuts[.capture] == updatedCapture && applied?.shortcuts[.pin] == .defaultPin)
        #expect(applied?.ignored == ["com.example.blender"] && applied?.copyAsFile == true
            && applied?.autoCheckUpdatesEnabled == false)
    }

    @MainActor
    private func findSwitch(titled title: String, in view: NSView) -> NSSwitch? {
        for subview in view.subviews {
            if let toggle = subview as? NSSwitch, toggle.accessibilityLabel() == title { return toggle }
            if let found = findSwitch(titled: title, in: subview) { return found }
        }
        return nil
    }

    @MainActor
    @Test(
        "Recording triggers pause/resume hotkey callbacks and resetting defaults cancels recording and resets title"
    )
    func recordingSuspendsHotKeysAndResetCancelsRecording() throws {
        var recordingStates: [Bool] = []
        let suiteName = "PinSnapTests.ShortcutWindow.Recording.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let controller = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(
                shortcuts: [.capture: .defaultCapture, .pin: .defaultPin],
                ignoredBundleIDs: [],
                copyAsFileEnabled: false
            ),
            launchAtLoginService: ShortcutTestLaunchAtLogin(),
            savePreferencesStore: SavePreferencesStore(defaults: defaults),
            initialTab: .shortcuts,
            onApply: { _ in true }
        )
        controller.onRecordingStateChanged = { recordingStates.append($0) }

        let captureRecorder = try #require(findButton(titled: "F1", in: controller.window?.contentView))
        captureRecorder.performClick(nil)
        #expect(captureRecorder.title == L10n.tr("settings.shortcuts.recording"))
        #expect(recordingStates == [true])

        controller.selectTab(.save)
        #expect(captureRecorder.title == "F1")
        #expect(recordingStates == [true, false])
    }

    @Test("Multi-action shortcut registry supports optional action persistence, clearing, and conflict detection")
    func multiActionRegistryAndConflictDetection() throws {
        let suiteName = "PinSnapTests.ShortcutStore.Multi.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ShortcutStore(defaults: defaults)
        #expect(store.shortcut(for: .captureOCR) == nil)

        let ocrKey = HotKeyShortcut(keyCode: UInt32(kVK_F7), carbonModifiers: 0)
        store.setShortcut(ocrKey, for: .captureOCR)
        #expect(store.shortcut(for: .captureOCR) == ocrKey)

        store.setShortcut(nil, for: .captureOCR)
        #expect(store.shortcut(for: .captureOCR) == nil)

        let conflict = ShortcutStore.findConflict(in: [
            .capture: .defaultCapture,
            .pin: .defaultPin,
            .captureOCR: .defaultCapture
        ])
        #expect(conflict?.0 == .capture)
        #expect(conflict?.1 == .captureOCR)
        #expect(ShortcutStore.findConflict(in: [.capture: .defaultCapture, .pin: .defaultPin]) == nil)
    }

    @Test("Ignored app Bundle ID list normalizes, deduplicates, and matches case-insensitively")
    func ignoredBundleIdentifiersNormalizationAndMatching() throws {
        let suiteName = "PinSnapTests.ShortcutStore.Ignore.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ShortcutStore(defaults: defaults)
        store.ignoredBundleIdentifiers = ["  Com.Blender.App ", "com.blender.app", "", "com.adobe.Photoshop"]
        #expect(store.ignoredBundleIdentifiers == ["com.blender.app", "com.adobe.photoshop"])
        #expect(store.shouldIgnoreHotKey(forBundleID: "COM.BLENDER.APP"))
        #expect(store.shouldIgnoreHotKey(forBundleID: "com.adobe.photoshop"))
        #expect(!store.shouldIgnoreHotKey(forBundleID: "com.apple.Safari"))
        #expect(!store.shouldIgnoreHotKey(forBundleID: nil))
    }

    @Test("Temporary PNG file storage cleans up by retention limit and removes the directory on cleanupAll")
    func tempScreenshotFileStorePrunesAndCleansUp() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapTests-TempStore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 2)
        guard let context = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            Issue.record("Unable to create test image")
            return
        }

        var createdURLs: [URL] = []
        for _ in 0 ..< 4 {
            let url = try #require(store.writeTemporaryPNG(image))
            #expect(FileManager.default.fileExists(atPath: url.path))
            createdURLs.append(url)
        }
        #expect(Set(createdURLs).count == 4)
        let remaining = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
        #expect(remaining.count == 2)
        if let latest = createdURLs.last {
            #expect(FileManager.default.fileExists(atPath: latest.path))
        }

        store.cleanupAll()
        #expect(!FileManager.default.fileExists(atPath: tempDir.path))
    }

    @MainActor
    private func findButton(titled title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title {
            return button
        }
        for subview in view.subviews {
            if let found = findButton(titled: title, in: subview) {
                return found
            }
        }
        return nil
    }
}
