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

    @Test("新增 4 个可选全局热键默认 nil、兼容旧配置且参与冲突检测")
    func optionalHotKeyActionsDefaultsAndConflicts() throws {
        let suiteName = "PinSnapTests.OptionalHotKeys.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 模拟旧版本已保存配置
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

    @Test("多 Tab 偏好设置窗口支持加载、保存与恢复默认")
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

        let saveButton = try #require(findButton(titled: "保存", in: controller.window?.contentView))
        saveButton.performClick(nil)
        #expect(applied == initial)

        let resetButton = try #require(findButton(titled: "恢复默认", in: controller.window?.contentView))
        resetButton.performClick(nil)
        saveButton.performClick(nil)
        #expect(applied?.delayedCaptureSeconds == 3)
        #expect(applied?.defaultPinShadowEnabled == true)
        #expect(applied?.magnifierEnabled == true)
        #expect(applied?.windowSnappingEnabled == false)
        #expect(applied?.autoCheckUpdatesEnabled == true)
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
}
