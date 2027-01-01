import AppKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct SettingsVisualRegressionTests {
    private final class StubLaunchAtLogin: LaunchAtLoginProviding {
        var state: LaunchAtLoginState = .disabled

        func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState {
            state = enabled ? .enabled : .disabled
            return state
        }

        func openLoginItemsSettings() {}
    }

    @Test("Settings switch defers responder acceptance to native NSSwitch and tracks focus ring state")
    func switchFocusRingTracksFirstResponder() throws {
        let controller = makeSettingsController(initialTab: .general)
        defer { controller.close() }
        let window = try #require(controller.window)
        let contentView = try #require(window.contentView)
        let switches = findViews(in: contentView, ofType: SettingsSwitch.self)
        let first = try #require(switches.first)
        let second = try #require(switches.dropFirst().first)

        let nativeSwitch = NSSwitch()
        #expect(first.acceptsFirstResponder == nativeSwitch.acceptsFirstResponder)
        #expect(!first.isFocusRingVisible)
        #expect(!second.isFocusRingVisible)

        first.isEnabled = false
        #expect(!first.acceptsFirstResponder)
        #expect(!first.isFocusRingVisible)
        first.isEnabled = true

        first.refusesFirstResponder = true
        #expect(!first.acceptsFirstResponder)
        first.refusesFirstResponder = false

        #expect(window.makeFirstResponder(first))
        #expect(first.isFocusRingVisible)
        #expect(!second.isFocusRingVisible)

        first.isEnabled = false
        #expect(!first.isFocusRingVisible)
        first.isEnabled = true

        #expect(window.makeFirstResponder(second))
        #expect(!first.isFocusRingVisible)
        #expect(second.isFocusRingVisible)
    }

    @Test("Sidebar uses native source-list selection and SF Symbol icons without an opaque overlay")
    func sidebarUsesNativeSourceListAndSystemSymbols() throws {
        let controller = makeSettingsController(initialTab: .general)
        defer { controller.close() }
        let splitVC = try #require(controller.window?.contentViewController as? NSSplitViewController)
        let sidebarVC = try #require(splitVC.splitViewItems.first?.viewController)
        let opaqueThemedViews = findViews(in: sidebarVC.view, ofType: SettingsThemedView.self)
        #expect(opaqueThemedViews.isEmpty)

        let outlineView = try #require(findViews(in: sidebarVC.view, ofType: NSOutlineView.self).first)
        #expect(outlineView.style == .sourceList)
        #expect(outlineView.selectionHighlightStyle != .none)

        controller.selectTab(.save)
        #expect(outlineView.selectedRow == 2)
        let cell = try #require(outlineView.view(
            atColumn: 0,
            row: 2,
            makeIfNecessary: true
        ) as? SettingsSidebarCellView)
        #expect(cell.imageView?.image != nil)
        #expect(cell.textField?.stringValue == SettingsTab.save.title)
    }

    @Test("Settings controls use native AppKit controls and semantic accent colors")
    func nativeAppKitControlsAndSemanticPalette() throws {
        let controller = makeSettingsController(initialTab: .capturePin)
        defer { controller.close() }
        let contentView = try #require(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        #expect(SettingsPalette.accent == NSColor.controlAccentColor)
        #expect(SettingsPalette.windowBackground == NSColor.windowBackgroundColor)

        let toggle = try #require(findViews(in: contentView, ofType: SettingsSwitch.self).first)
        let slider = try #require(findViews(in: contentView, ofType: SettingsSlider.self).first)
        let popup = try #require(findViews(in: contentView, ofType: SettingsPopUpButton.self).first)
        let stepper = try #require(findViews(in: contentView, ofType: SettingsStepperField.self).first)
        #expect(stepper.stepper.minValue == 1)
        #expect(stepper.stepper.maxValue == 15)

        if #available(macOS 26.0, *) {
            #expect(toggle.prefersCompactControlSizeMetrics)
            #expect(slider.prefersCompactControlSizeMetrics)
            #expect(popup.prefersCompactControlSizeMetrics)
        }

        let primary = SettingsButton(title: "Save", style: .primary)
        #expect(primary.usesNativeBezel)
        if #available(macOS 26.0, *) {
            #expect(primary.tintProminence == .primary)
        } else {
            #expect(primary.bezelColor == .controlAccentColor)
        }
    }

    @Test("Settings switch ignores modified and repeating Space key events")
    func settingsSwitchIgnoresModifiedAndRepeatSpace() throws {
        let toggle = SettingsSwitch()
        toggle.state = .off

        for flags in [NSEvent.ModifierFlags.command, .control, .option] {
            try toggle.keyDown(with: makeSpaceKeyEvent(modifiers: flags))
            #expect(toggle.state == .off)
        }

        try toggle.keyDown(with: makeSpaceKeyEvent(isARepeat: true))
        #expect(toggle.state == .off)

        try toggle.keyDown(with: makeSpaceKeyEvent())
        #expect(toggle.state == .on)
    }

    @Test("Settings switch keeps native accessibility value synchronized across non-state mutations")
    func settingsSwitchKeepsNativeAccessibilityValueSynchronized() {
        let toggle = SettingsSwitch()
        let native = NSSwitch()
        #expect(toggle.accessibilityRole() == native.accessibilityRole())
        #expect(toggle.accessibilitySubrole() == native.accessibilitySubrole())

        toggle.integerValue = 1
        let onValue = toggle.perform(#selector(NSAccessibilityProtocol.accessibilityValue))?.takeUnretainedValue()
        #expect((onValue as? NSNumber)?.intValue == 1)

        toggle.integerValue = 0
        let offValue = toggle.perform(#selector(NSAccessibilityProtocol.accessibilityValue))?.takeUnretainedValue()
        #expect((offValue as? NSNumber)?.intValue == 0)
    }

    @Test("Detail controller rapid tab switch leaves returned pane frontmost")
    func detailControllerRapidSwitchBringsReturnedPaneToFront() {
        let detail = SettingsDetailViewController()
        let paneA = NSView()
        let paneB = NSView()
        let paneC = NSView()

        detail.showPane(paneA, title: "A")
        detail.showPane(paneB, title: "B")
        detail.showPane(paneC, title: "C")
        detail.showPane(paneA, title: "A")

        #expect(paneA.superview != nil)
        #expect(paneA.superview?.subviews.last === paneA)
        #expect(paneB.superview == nil)
        #expect(paneC.superview == nil)
    }

    @Test("Settings stepper keeps text field and native NSStepper synchronized without duplicate emissions")
    func settingsStepperSyncsTextAndNativeStepper() {
        var emitted: [Int] = []
        let field = SettingsStepperField(
            minValue: 1,
            maxValue: 15,
            initialValue: 3,
            fallbackValue: 3,
            accessibilityLabel: "Delay"
        )
        field.onValueChanged = { emitted.append($0) }

        #expect(field.value == 3)
        #expect(field.stepper.integerValue == 3)
        #expect(field.textField.accessibilityLabel() == "Delay")
        #expect(field.stepper.accessibilityLabel() == "Delay")

        // Unchanged blur emits nothing.
        field.controlTextDidEndEditing(Notification(
            name: NSControl.textDidEndEditingNotification,
            object: field.textField
        ))
        #expect(emitted.isEmpty)

        // Text -> stepper sync before stepping so live edits are not clobbered.
        field.textField.stringValue = "10"
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field.textField))
        #expect(field.stepper.integerValue == 10)

        field.stepper.integerValue = 11
        sendControlAction(field.stepper)
        #expect(field.value == 11)
        #expect(field.textField.stringValue == "11")
        #expect(emitted == [11])

        // Return (action + endEditing) emits only once for a single change.
        field.textField.stringValue = "99"
        sendControlAction(field.textField)
        field.controlTextDidEndEditing(Notification(
            name: NSControl.textDidEndEditingNotification,
            object: field.textField
        ))
        #expect(field.value == 15)
        #expect(field.stepper.integerValue == 15)
        #expect(emitted == [11, 15])

        // Invalid text leaves stepper at last valid value and steps cleanly from it.
        field.textField.stringValue = "abc"
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field.textField))
        #expect(field.stepper.integerValue == 15)
        field.stepper.integerValue = 14
        sendControlAction(field.stepper)
        #expect(field.value == 14)
        #expect(field.textField.stringValue == "14")
        #expect(emitted == [11, 15, 14])

        // Invalid text committed directly falls back cleanly.
        field.textField.stringValue = "abc"
        sendControlAction(field.textField)
        #expect(field.value == 3)
        #expect(field.stepper.integerValue == 3)
        #expect(emitted == [11, 15, 14, 3])
    }

    @Test("SettingsAddAppButton keeps idempotent title spacing across appearance, enabled, and title updates")
    func addAppButtonTitleSpacingIsIdempotent() {
        let button = SettingsAddAppButton(title: "Add Application…", target: nil, action: nil)
        #expect(button.attributedTitle.string == " Add Application…")

        button.viewDidChangeEffectiveAppearance()
        button.viewDidChangeEffectiveAppearance()
        button.isEnabled = false
        button.isEnabled = true
        #expect(button.attributedTitle.string == " Add Application…")

        button.title = "Add App"
        button.viewDidChangeEffectiveAppearance()
        #expect(button.attributedTitle.string == " Add App")
        #expect(button.accessibilityLabel() == "Add App")
    }

    @Test("Sidebar cell switches icon and title to contrasting color on emphasized selection background")
    func sidebarCellAdaptsColorsOnEmphasizedBackground() {
        let cell = SettingsSidebarCellView(frame: NSRect(x: 0, y: 0, width: 180, height: 32))
        cell.configure(tab: .general, selected: true)
        #expect(cell.imageView?.contentTintColor == SettingsPalette.accent)
        #expect(cell.textField?.textColor == SettingsPalette.label)

        cell.backgroundStyle = .emphasized
        #expect(cell.imageView?.contentTintColor == .alternateSelectedControlTextColor)
        #expect(cell.textField?.textColor == .alternateSelectedControlTextColor)

        cell.backgroundStyle = .normal
        #expect(cell.imageView?.contentTintColor == SettingsPalette.accent)
        #expect(cell.textField?.textColor == SettingsPalette.label)
    }

    @Test("ShortcutRecorderButton suppresses native focus ring while recording to prevent double rings")
    func shortcutRecorderSuppressesNativeFocusRingWhileRecording() {
        let recorder = ShortcutRecorderButton(shortcut: .defaultCapture)
        recorder.frame = NSRect(x: 0, y: 0, width: 100, height: 26)
        #expect(recorder.focusRingMaskBounds == recorder.bounds)

        recorder.beginRecording()
        #expect(recorder.isRecording)
        #expect(recorder.focusRingMaskBounds == .zero)

        recorder.cancelRecording()
        #expect(!recorder.isRecording)
        #expect(recorder.focusRingMaskBounds == recorder.bounds)
    }

    @Test("CodeCardDockView keeps an adaptive dark hairline border in Light Mode")
    func codeCardDockBorderAdaptsToLightMode() throws {
        let dock = CodeCardDockView(frame: NSRect(x: 0, y: 0, width: 640, height: 56))
        dock.appearance = NSAppearance(named: .aqua)
        dock.viewDidChangeEffectiveAppearance()

        let cgColor = try #require(dock.layer?.borderColor)
        let resolved = try #require(NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB))
        #expect(resolved.alphaComponent > 0.05)
        #expect(resolved.redComponent < 0.5)
        #expect(resolved.greenComponent < 0.5)
        #expect(resolved.blueComponent < 0.5)
    }

    private func makeSettingsController(initialTab: SettingsTab) -> ShortcutSettingsWindowController {
        ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(shortcuts: [:], ignoredBundleIDs: [], copyAsFileEnabled: false),
            launchAtLoginService: StubLaunchAtLogin(),
            savePreferencesStore: SavePreferencesStore(),
            initialTab: initialTab,
            onApply: { _ in true }
        )
    }

    private func makeSpaceKeyEvent(
        modifiers: NSEvent.ModifierFlags = [],
        isARepeat: Bool = false
    ) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: isARepeat,
            keyCode: 49
        ))
    }

    private func sendControlAction(_ control: NSControl) {
        guard let action = control.action else { return }
        NSApp.sendAction(action, to: control.target, from: control)
    }

    private func findViews<T: NSView>(in view: NSView, ofType type: T.Type) -> [T] {
        var result: [T] = []
        if let typed = view as? T { result.append(typed) }
        for subview in view.subviews {
            result += findViews(in: subview, ofType: type)
        }
        return result
    }
}
