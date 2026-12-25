import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct SettingsWindowTests {
    private final class StubLaunchAtLogin: LaunchAtLoginProviding {
        var state: LaunchAtLoginState = .disabled
        func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState {
            state = enabled ? .enabled : .disabled
            return state
        }

        func openLoginItemsSettings() {}
    }

    @Test(
        "Four new optional global hotkeys default nil, stay compatible with old configs, and detect conflicts"
    )
    func optionalHotKeyActionsDefaultsAndConflicts() throws {
        let suiteName = "PinSnapTests.OptionalHotKeys.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Simulate configuration saved by an older version
        defaults.set(Int(kVK_F2), forKey: "shortcut.capture.keyCode")
        defaults.set(0, forKey: "shortcut.capture.modifiers")
        let store = ShortcutStore(defaults: defaults)
        #expect(store.captureShortcut.keyCode == UInt32(kVK_F2))
        #expect(store.pinShortcut == .defaultPin)
        #expect(store.shortcut(for: .togglePinsVisibility) == nil)
        #expect(store.shortcut(for: .restoreAllMouseEvents) == nil)
        #expect(store.shortcut(for: .reopenLastClosedPin) == nil)
        #expect(store.shortcut(for: .delayedCapture) == nil)

        let f9 = HotKeyShortcut(keyCode: UInt32(kVK_F9), carbonModifiers: 0)
        store.setShortcut(f9, for: .delayedCapture)
        #expect(store.shortcut(for: .delayedCapture) == f9)

        let conflict = ShortcutStore.findConflict(in: [
            .capture: .defaultCapture,
            .pin: .defaultPin,
            .togglePinsVisibility: f9,
            .delayedCapture: f9
        ])
        #expect(conflict?.0 == .togglePinsVisibility)
        #expect(conflict?.1 == .delayedCapture)
    }

    @Test("Multi-tab settings window supports loading, saving, and resetting defaults")
    func multiTabSettingsWindowSaveAndReset() throws {
        let suiteName = "PinSnapTests.SettingsWindow.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let saveStore = SavePreferencesStore(defaults: defaults)

        var applied: AppSettingsSnapshot?
        let initial = AppSettingsSnapshot(
            shortcuts: [.capture: .defaultCapture, .pin: .defaultPin],
            ignoredBundleIDs: ["com.example.app"],
            copyAsFileEnabled: true,
            magnifierEnabled: false,
            windowSnappingEnabled: true,
            autoCheckUpdatesEnabled: false,
            delayedCaptureSeconds: 5,
            defaultPinShadowEnabled: false,
            savePreferences: SavePreferences(
                defaultFormat: .jpeg,
                compressionQuality: 0.75,
                fileNameTemplate: "Snap_{counter}",
                autoSaveEnabled: true
            )
        )
        let controller = ShortcutSettingsWindowController(
            snapshot: initial,
            launchAtLoginService: StubLaunchAtLogin(),
            savePreferencesStore: saveStore,
            initialTab: .general,
            onApply: { snapshot in
                applied = snapshot
                return true
            }
        )

        let saveButton = try #require(findButton(
            titled: L10n.tr("settings.button.save"),
            in: controller.window?.contentView
        ))
        saveButton.performClick(nil)
        #expect(applied == initial)

        let resetButton = try #require(findButton(
            titled: L10n.tr("settings.button.reset"),
            in: controller.window?.contentView
        ))
        resetButton.performClick(nil)
        saveButton.performClick(nil)
        #expect(applied?.delayedCaptureSeconds == 3)
        #expect(applied?.defaultPinShadowEnabled == true)
        #expect(applied?.magnifierEnabled == true)
        #expect(applied?.windowSnappingEnabled == false); #expect(applied?.autoCheckUpdatesEnabled == true)
        #expect(applied?.copyAsFileEnabled == false)
        #expect(applied?.savePreferences.defaultFormat == .png)
        #expect(applied?.savePreferences.autoSaveEnabled == false)
    }

    private func findButton(titled title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title { return button }
        for subview in view.subviews {
            if let found = findButton(titled: title, in: subview) { return found }
        }
        return nil
    }

    @Test("App preferences store reads legacy keys uniformly, saves, and clamps invalid delay seconds")
    func appPreferencesStoreReadsLegacyKeysAndClamps() throws {
        let suiteName = "PinSnapTests.AppPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppPreferencesStore(defaults: defaults)
        #expect(store.load() == AppPreferences())

        defaults.set(false, forKey: "capture.magnifierEnabled")
        defaults.set(true, forKey: "capture.windowSnappingEnabled")
        defaults.set(true, forKey: "capture.copyAsFileEnabled")
        defaults.set(99, forKey: "capture.delayedSeconds")
        defaults.set(false, forKey: "pin.defaultShadowEnabled")
        let loaded = store.load()
        #expect(loaded.magnifierEnabled == false)
        #expect(loaded.windowSnappingEnabled == true)
        #expect(loaded.copyAsFileEnabled == true)
        #expect(loaded.delayedCaptureSeconds == 15)
        #expect(loaded.defaultPinShadowEnabled == false)

        var updated = loaded
        updated.delayedCaptureSeconds = 0
        store.save(updated)
        #expect(store.load().delayedCaptureSeconds == 1)
    }
}
