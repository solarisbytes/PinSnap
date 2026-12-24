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

    @Test("组合键格式化、修饰键转换与合法性校验正确")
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
        #expect(HotKeyShortcut(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(cmdKey)).displayString == "⌘Space")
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

        // 裸字母与越界修饰位也应回退到默认快捷键
        defaults.set(kVK_ANSI_A, forKey: "shortcut.capture.keyCode")
        defaults.set(0, forKey: "shortcut.capture.modifiers")
        defaults.set(kVK_F5, forKey: "shortcut.pin.keyCode")
        defaults.set(0x8000_0000, forKey: "shortcut.pin.modifiers")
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
    @Test("录制时触发暂停/恢复热键回调，且恢复默认会取消录制态并重置标题")
    func recordingSuspendsHotKeysAndResetCancelsRecording() throws {
        var recordingStates: [Bool] = []
        let controller = ShortcutSettingsWindowController(
            capture: .defaultCapture,
            pin: .defaultPin,
            onApply: { _, _ in true }
        )
        controller.onRecordingStateChanged = { recordingStates.append($0) }

        let captureRecorder = try #require(findButton(titled: "F1", in: controller.window?.contentView))
        captureRecorder.performClick(nil)
        #expect(captureRecorder.title == "请按下快捷键…")
        #expect(recordingStates == [true])

        let resetButton = try #require(findButton(titled: "恢复默认", in: controller.window?.contentView))
        resetButton.performClick(nil)
        #expect(captureRecorder.title == "F1")
        #expect(recordingStates == [true, false])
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
