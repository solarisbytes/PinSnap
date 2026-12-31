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
            defaultPinCornerRadius: 16,
            savePreferences: SavePreferences(
                defaultFormat: .jpeg, compressionQuality: 0.75, fileNameTemplate: "Snap_{counter}",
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
        #expect(applied?.defaultPinCornerRadius == PinGeometry.defaultCornerRadius)
        #expect(applied?.magnifierEnabled == true)
        #expect(applied?.windowSnappingEnabled == false); #expect(applied?.autoCheckUpdatesEnabled == true)
        #expect(applied?.copyAsFileEnabled == false)
        #expect(applied?.savePreferences.defaultFormat == .png)
        #expect(applied?.savePreferences.autoSaveEnabled == false)
    }

    @Test("Scrollable settings tabs use flipped document views so content starts at the top")
    func scrollableSettingsTabsUseFlippedDocumentViews() throws {
        let tabs: [(view: NSView, expectedTopInset: CGFloat)] = [
            (SettingsGeneralTabView(launchAtLoginService: StubLaunchAtLogin()), 18),
            (SettingsCapturePinTabView(), 18),
            (SettingsShortcutsTabView(shortcuts: [:]), 8)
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
        let radiusField = try #require(findCornerRadiusField(in: tab))
        radiusField.stringValue = "12.6"
        #expect(tab.defaultPinCornerRadius == 13)
        radiusField.stringValue = "0.4"
        #expect(tab.defaultPinCornerRadius == 0)
        radiusField.stringValue = "abc"
        #expect(tab.defaultPinCornerRadius == PinGeometry.defaultCornerRadius)
        radiusField.stringValue = ""
        #expect(tab.defaultPinCornerRadius == PinGeometry.defaultCornerRadius)
    }

    @Test("Sidebar surface mounts content inside glass contentView and sidebar item supports press without drag")
    func sidebarSurfaceAndItemContracts() throws {
        let (surface, contentContainer) = SettingsDesignSystem.makeSidebarSurfaceView()
        if #available(macOS 26.0, *) {
            let glass = try #require(surface as? NSGlassEffectView)
            #expect(glass.contentView === contentContainer)
        } else {
            #expect(surface === contentContainer)
        }

        let item = SettingsSidebarItemView(tab: .capturePin)
        #expect(!item.mouseDownCanMoveWindow)
        var selected: SettingsTab?
        item.onSelect = { selected = $0 }
        #expect(item.accessibilityPerformPress())
        #expect(selected == .capturePin)
    }

    @Test("StepperPresetField omits empty leading label and General tab restores MCP status dot on toggle roundtrip")
    func stepperEmptyLabelAndMCPToggleDotRestoration() throws {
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

        let tab = SettingsGeneralTabView(launchAtLoginService: StubLaunchAtLogin())
        tab.mcpServerEnabled = true
        tab.updateMCPStatus(
            text: "Running",
            screenRecordingGranted: true,
            isError: false,
            isListening: true
        )
        let pill = try #require(findViews(in: tab, ofType: SettingsStatusPillView.self).first {
            $0.text == "Running"
        })
        #expect(pill.dotColor == .systemGreen)

        let switches = findViews(in: tab, ofType: NSSwitch.self)
        let mcpSwitch = try #require(switches.last)
        mcpSwitch.performClick(nil)
        #expect(!tab.mcpServerEnabled)
        #expect(pill.dotColor == .tertiaryLabelColor)
        mcpSwitch.performClick(nil)
        #expect(tab.mcpServerEnabled)
        #expect(pill.dotColor == .systemGreen)
    }

    private func findCornerRadiusField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.accessibilityIdentifier() == "settings.defaultPinCornerRadius" {
            return field
        }
        for subview in view.subviews {
            if let found = findCornerRadiusField(in: subview) { return found }
        }
        return nil
    }
}
