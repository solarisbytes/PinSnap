import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PinSnap
import Testing

@MainActor
private final class RegressionLaunchAtLogin: LaunchAtLoginProviding {
    var state: LaunchAtLoginState = .disabled
    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState {
        state = enabled ? .enabled : .disabled
        return state
    }

    func openLoginItemsSettings() {}
}

@MainActor
struct SettingsRegressionTests {
    @Test("Shortcut recorder resumes recording state before applying a newly recorded shortcut")
    func shortcutRecorderCallbackOrderAndErrorClearing() throws {
        var order: [String] = []
        var message = "old error"
        let recorder = ShortcutRecorderButton(shortcut: .defaultCapture)
        recorder.onValidationMessage = { message = $0 }
        recorder.onEndRecording = { order.append("end") }
        recorder.onShortcutChanged = { order.append("changed") }
        recorder.beginRecording()

        let event = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: UInt16(kVK_F5)
        ))
        recorder.keyDown(with: event)

        #expect(order == ["end", "changed"])
        #expect(recorder.shortcut == HotKeyShortcut(keyCode: UInt32(kVK_F5), carbonModifiers: 0))
        #expect(!recorder.isRecording)

        message = "stale error"
        _ = recorder.resignFirstResponder()
        #expect(message.isEmpty)
    }

    @Test("MCP invalid port blocks enabling and shows inline status until a valid port is committed")
    func mcpInvalidPortBlocksEnable() throws {
        let tab = SettingsMCPView()
        var changes: [MCPPreferences] = []
        tab.onPreferencesChanged = { changes.append($0) }
        let portField = try #require(findField(identifier: "settings.mcpPort", in: tab))
        portField.stringValue = "80"

        tab.mcpSwitchControl.performClick(nil)
        #expect(tab.mcpServerEnabled)
        #expect(changes.isEmpty)
        #expect(tab.mcpStatusText == L10n.tr("settings.mcp.statusInvalidPort"))
        #expect(!tab.isMCPPortValid)

        portField.stringValue = "43789"
        sendFieldAction(portField)
        #expect(changes.last == MCPPreferences(enabled: true, port: 43789))
    }

    @Test("MCP action note stays hidden while server is disabled and retry enters starting state")
    func mcpDisabledNoteAndRetryState() {
        let disabled = SettingsMCPView()
        disabled.showMCPStatusMessage("hidden note")
        #expect(disabled.actionNoteRow?.isHidden == true)

        let retryTab = SettingsMCPView()
        retryTab.mcpServerEnabled = true
        retryTab.updateMCPStatus(text: "Error", screenRecordingGranted: true, isError: true)
        #expect(!retryTab.retryButton.isHidden)
        var retries = 0
        retryTab.onMCPRetry = { retries += 1 }
        retryTab.retryClicked()
        #expect(retries == 1)
        #expect(retryTab.retryButton.isHidden)
        #expect(retryTab.mcpStatusText == L10n.tr("settings.mcp.statusStarting"))
    }

    @Test("Whiteboard background change preserves the last valid dimensions when size input is invalid")
    func whiteboardBackgroundChangePreservesValidSize() throws {
        let tab = SettingsCapturePinTabView()
        var changes: [WhiteboardPreferences] = []
        tab.onWhiteboardPreferencesChanged = { changes.append($0) }
        tab.whiteboardPreferences = WhiteboardPreferences(
            backgroundColorHex: WhiteboardPreferences.defaultBackgroundHex,
            defaultWidth: 800,
            defaultHeight: 600
        )
        let widthField = try #require(findField(identifier: "settings.whiteboardWidth", in: tab))
        widthField.stringValue = "invalid"
        let popup = try #require(findPopup(in: tab))
        UIComponentFactory.selectPopupItem(popup, rawValue: WhiteboardBackgroundPreset.softGray.rawValue)
        if let action = popup.action {
            NSApp.sendAction(action, to: popup.target, from: popup)
        }
        #expect(changes.last?.backgroundColorHex == WhiteboardBackgroundPreset.softGray.rawValue)
        #expect(changes.last?.defaultWidth == 800)
        #expect(changes.last?.defaultHeight == 600)
    }

    @Test("Closing settings commits pending text edits")
    func windowShouldCloseCommitsPendingTemplateEdit() throws {
        var applied: AppSettingsSnapshot?
        let controller = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(shortcuts: [:], ignoredBundleIDs: [], copyAsFileEnabled: false),
            launchAtLoginService: RegressionLaunchAtLogin(),
            savePreferencesStore: SavePreferencesStore(),
            initialTab: .save,
            onApply: { snapshot in
                applied = snapshot
                return true
            }
        )
        defer { controller.close() }
        let field = try #require(findField(identifier: "settings.fileNameTemplate", in: controller.saveTabView))
        field.stringValue = "Shot_{counter}"
        let window = try #require(controller.window)
        #expect(controller.windowShouldClose(window))
        #expect(applied?.savePreferences.fileNameTemplate == "Shot_{counter}")
    }

    @Test("Language change rebuilds localized settings views and preserves MCP callbacks")
    func languageChangeRebuildsViewsAndCallbacks() async {
        var applied: AppSettingsSnapshot?
        var copyCalls = 0
        let controller = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(
                shortcuts: [:],
                ignoredBundleIDs: [],
                copyAsFileEnabled: false,
                appLanguage: .system
            ),
            launchAtLoginService: RegressionLaunchAtLogin(),
            savePreferencesStore: SavePreferencesStore(),
            initialTab: .general,
            onApply: { snapshot in
                applied = snapshot
                return true
            }
        )
        defer { controller.close() }
        controller.onCopyMCPConfig = { copyCalls += 1 }
        let oldGeneral = controller.generalTabView
        let oldMCP = controller.mcpTabView
        controller.generalTabView.onLanguageChanged?(.en)
        await waitForMainQueueTurn()

        #expect(applied?.appLanguage == .en)
        #expect(controller.generalTabView !== oldGeneral)
        #expect(controller.mcpTabView !== oldMCP)
        controller.mcpTabView.onCopyMCPConfig?()
        #expect(copyCalls == 1)
    }

    @Test("Custom settings text field preserves its initial string and remains editable")
    func settingsTextFieldInitialString() {
        let field = SettingsTextField(string: "640", height: 26)
        #expect(field.stringValue == "640")
        #expect(field.isEditable)
        #expect(field.isSelectable)
        field.isInvalid = true
        #expect(field.isInvalid)
        field.isInvalid = false
        #expect(!field.isInvalid)
    }

    @Test("Settings switch toggles from the Space key and keeps its state in sync")
    func settingsSwitchSpaceKeyToggle() throws {
        let tab = SettingsMCPView()
        tab.mcpServerEnabled = false
        let switchControl = tab.mcpSwitchControl
        let space = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))
        switchControl.keyDown(with: space)
        #expect(switchControl.state == .on)
        #expect(tab.mcpServerEnabled)
        switchControl.keyDown(with: space)
        #expect(switchControl.state == .off)
        #expect(!tab.mcpServerEnabled)
    }

    @Test("Settings stepper clamps text input and arrow actions consistently")
    func settingsStepperFieldClampsValues() {
        let stepper = SettingsStepperField(
            minValue: 1,
            maxValue: 15,
            initialValue: 3,
            fallbackValue: 3
        )
        #expect(stepper.value == 3)
        stepper.textField.stringValue = "99"
        if let action = stepper.textField.action {
            NSApp.sendAction(action, to: stepper.textField.target, from: stepper.textField)
        }
        #expect(stepper.value == 15)
        #expect(stepper.textField.stringValue == "15")
        stepper.textField.stringValue = "bad"
        if let action = stepper.textField.action {
            NSApp.sendAction(action, to: stepper.textField.target, from: stepper.textField)
        }
        #expect(stepper.value == 3)
        #expect(stepper.textField.stringValue == "3")
    }

    private func findPopup(in view: NSView) -> NSPopUpButton? {
        if let popup = view as? NSPopUpButton { return popup }
        for subview in view.subviews {
            if let found = findPopup(in: subview) { return found }
        }
        return nil
    }

    private func findField(identifier: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.accessibilityIdentifier() == identifier {
            return field
        }
        for subview in view.subviews {
            if let found = findField(identifier: identifier, in: subview) { return found }
        }
        return nil
    }

    private func sendFieldAction(_ field: NSTextField) {
        guard let action = field.action else { return }
        NSApp.sendAction(action, to: field.target, from: field)
    }

    private func waitForMainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }
}
