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

    @Test("Settings window applies changes immediately without Save or Reset buttons")
    func instantApplySettingsWindow() throws {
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
            defaultPinCornerRadius: 16,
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
        let contentView = try #require(controller.window?.contentView)
        let buttons = findViews(in: contentView, ofType: NSButton.self)
        #expect(!buttons.contains { $0.keyEquivalent == "\r" })

        controller.selectTab(.capturePin)
        let magnifierSwitch = try #require(findSwitch(
            titled: L10n.tr("settings.general.magnifier"),
            in: contentView
        ))
        magnifierSwitch.performClick(nil)
        #expect(applied?.magnifierEnabled == true)
        #expect(controller.capturePinTabView.magnifierEnabled == true)

        controller.selectTab(.general)
        let updateSwitch = try #require(findSwitch(
            titled: L10n.tr("settings.general.autoCheckUpdates"),
            in: contentView
        ))
        updateSwitch.performClick(nil)
        #expect(applied?.autoCheckUpdatesEnabled == true)
    }

    @Test("Scrollable settings tabs use flipped document views so content starts at the top")
    func scrollableSettingsTabsUseFlippedDocumentViews() throws {
        let tabs: [(view: NSView, expectedTopInset: CGFloat)] = [
            (SettingsGeneralTabView(launchAtLoginService: StubLaunchAtLogin()), SettingsDesignSystem.contentTopInset),
            (SettingsCapturePinTabView(), SettingsDesignSystem.contentTopInset),
            (SettingsSaveTabView(savePreferencesStore: SavePreferencesStore()), SettingsDesignSystem.contentTopInset),
            (SettingsShortcutsTabView(shortcuts: [:]), SettingsDesignSystem.contentTopInset),
            (SettingsMCPView(), SettingsDesignSystem.contentTopInset)
        ]

        for (tab, expectedTopInset) in tabs {
            tab.frame = NSRect(x: 0, y: 0, width: 540, height: 600)
            tab.layoutSubtreeIfNeeded()
            let formScrollViews = findViews(in: tab, ofType: NSScrollView.self).filter { scrollView in
                scrollView.documentView?.subviews.contains { $0 is NSStackView } == true
            }
            let formScrollView = try #require(formScrollViews.first)
            let documentView = try #require(formScrollView.documentView)
            let stack = try #require(documentView.subviews.compactMap { $0 as? NSStackView }.first)
            let firstRow = try #require(stack.arrangedSubviews.first)
            let firstRowInDocument = firstRow.convert(firstRow.bounds, to: documentView)

            #expect(documentView.isFlipped)
            #expect(documentView.frame.height > 0)
            #expect(formScrollView.contentView.bounds.minY == 0)
            #expect(abs(firstRowInDocument.minY - expectedTopInset) < 1)
            #expect(firstRowInDocument.maxY <= formScrollView.contentView.bounds.height)
        }
    }

    private func findViews<T: NSView>(in view: NSView, ofType type: T.Type) -> [T] {
        var result: [T] = []
        if let typed = view as? T { result.append(typed) }
        for subview in view.subviews {
            result += findViews(in: subview, ofType: type)
        }
        return result
    }

    private func findButton(titled title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title { return button }
        for subview in view.subviews {
            if let found = findButton(titled: title, in: subview) { return found }
        }
        return nil
    }

    private func findSwitch(titled title: String, in view: NSView) -> NSSwitch? {
        for subview in view.subviews {
            if let toggle = subview as? NSSwitch, toggle.accessibilityLabel() == title { return toggle }
            if let found = findSwitch(titled: title, in: subview) { return found }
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
        defaults.set(80.0, forKey: "pin.defaultCornerRadius")
        let loaded = store.load()
        #expect(loaded.magnifierEnabled == false)
        #expect(loaded.windowSnappingEnabled == true)
        #expect(loaded.copyAsFileEnabled == true)
        #expect(loaded.delayedCaptureSeconds == 15)
        #expect(loaded.defaultPinShadowEnabled == false)
        #expect(loaded.defaultPinCornerRadius == PinGeometry.maxCornerRadius)

        var updated = loaded
        updated.delayedCaptureSeconds = 0
        updated.defaultPinCornerRadius = -5
        store.save(updated)
        #expect(store.load().delayedCaptureSeconds == 1)
        #expect(store.load().defaultPinCornerRadius == 0)

        defaults.set(Double.nan, forKey: "pin.defaultCornerRadius")
        #expect(store.load().defaultPinCornerRadius == PinGeometry.defaultCornerRadius)
        defaults.set(Double.infinity, forKey: "pin.defaultCornerRadius")
        #expect(store.load().defaultPinCornerRadius == PinGeometry.defaultCornerRadius)
        defaults.removeObject(forKey: "pin.defaultCornerRadius")
        #expect(store.load().defaultPinCornerRadius == PinGeometry.defaultCornerRadius)

        let tab = SettingsCapturePinTabView()
        tab.defaultPinCornerRadius = 12.6
        #expect(tab.defaultPinCornerRadius == 13)
        tab.defaultPinCornerRadius = 0.4
        #expect(tab.defaultPinCornerRadius == 0)
    }

    @Test("Whiteboard size validation rejects out-of-range values and only applies valid sizes")
    func whiteboardSizeValidation() throws {
        let tab = SettingsCapturePinTabView()
        var changed: WhiteboardPreferences?
        tab.onWhiteboardPreferencesChanged = { changed = $0 }

        let widthField = try #require(findField(identifier: "settings.whiteboardWidth", in: tab))
        let heightField = try #require(findField(identifier: "settings.whiteboardHeight", in: tab))

        widthField.stringValue = "100"
        sendFieldAction(widthField)
        #expect(changed == nil)

        heightField.stringValue = "9999"
        sendFieldAction(heightField)
        #expect(changed == nil)

        widthField.stringValue = "800"
        heightField.stringValue = "600"
        sendFieldAction(widthField)
        #expect(changed?.defaultWidth == 800)
        #expect(changed?.defaultHeight == 600)
    }

    @Test("Sidebar uses native split view and source list; selecting tabs swaps the detail pane")
    func nativeSidebarAndTabSwitching() throws {
        let controller = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(shortcuts: [:], ignoredBundleIDs: [], copyAsFileEnabled: false),
            launchAtLoginService: StubLaunchAtLogin(),
            savePreferencesStore: SavePreferencesStore(),
            initialTab: .general,
            onApply: { _ in true }
        )
        defer { controller.close() }
        let contentView = try #require(controller.window?.contentView)
        #expect(controller.window?.contentViewController is NSSplitViewController)
        let outlineView = try #require(findViews(in: contentView, ofType: NSOutlineView.self).first)
        #expect(outlineView.style == .sourceList)

        #expect(controller.generalTabView.isDescendant(of: contentView))
        controller.selectTab(.save)
        contentView.layoutSubtreeIfNeeded()
        #expect(controller.saveTabView.isDescendant(of: contentView))
        #expect(!controller.generalTabView.isDescendant(of: contentView))
        controller.selectTab(.mcp)
        contentView.layoutSubtreeIfNeeded()
        #expect(controller.mcpTabView.isDescendant(of: contentView))
    }

    @Test("StepperPresetField omits empty leading label and MCP status colors follow state")
    func stepperEmptyLabelAndMCPStatusColors() throws {
        let emptyLabelField = StepperPresetField(
            labelText: "",
            minValue: 1,
            maxValue: 15,
            initialValue: 3,
            presets: [3, 5],
            fallbackValue: 3
        )
        let row = try #require(emptyLabelField.subviews.first as? NSStackView)
        #expect(row.arrangedSubviews.first === emptyLabelField.textField)

        let tab = SettingsMCPView()
        tab.mcpServerEnabled = true
        tab.updateMCPStatus(
            text: "Running",
            screenRecordingGranted: true,
            isError: false,
            isListening: true
        )
        #expect(tab.mcpStatusText == "Running")
        #expect(tab.mcpStatusDotColor == .systemGreen)

        let mcpSwitch = tab.mcpSwitchControl
        mcpSwitch.performClick(nil)
        #expect(!tab.mcpServerEnabled)
        #expect(tab.mcpStatusDotColor == .tertiaryLabelColor)
        mcpSwitch.performClick(nil)
        #expect(tab.mcpServerEnabled)
        #expect(tab.mcpStatusDotColor == .systemOrange)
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
}
