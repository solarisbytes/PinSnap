import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PinSnap
import Testing

struct ShortcutStoreTests {
    @Test("默认快捷键为 F1 截图与 F3 贴图，并支持持久化读写")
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

    @Test("损坏的负数或越界 UserDefaults 值安全回退到默认快捷键")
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
    }

    @MainActor
    @Test("快捷键设置窗口关闭后再次调用仍触发 onClose 且保留保存回调")
    func settingsControllerCloseAndSaveLifecycle() throws {
        var closeCount = 0
        var applied: (HotKeyShortcut, HotKeyShortcut)?
        let controller = ShortcutSettingsWindowController(
            capture: .defaultCapture,
            pin: .defaultPin,
            onApply: { capture, pin in
                applied = (capture, pin)
                return true
            }
        )
        controller.onClose = { closeCount += 1 }
        controller.window?.close()
        #expect(closeCount == 1)

        let updatedCapture = HotKeyShortcut(keyCode: UInt32(kVK_F5), carbonModifiers: 0)
        controller.reload(capture: updatedCapture, pin: .defaultPin)

        let saveButton = try #require(findButton(titled: "保存", in: controller.window?.contentView))
        saveButton.performClick(nil)
        #expect(applied?.0 == updatedCapture)
        #expect(applied?.1 == .defaultPin)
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
