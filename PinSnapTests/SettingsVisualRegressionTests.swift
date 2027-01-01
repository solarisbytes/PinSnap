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

    @Test("Sidebar row hover highlight is suppressed while the row is selected")
    func sidebarRowHoverSuppressedWhenSelected() {
        let row = SettingsSidebarRowView(frame: NSRect(x: 0, y: 0, width: 180, height: 34))
        row.setHovered(true)
        #expect(row.isHoverHighlightVisible)

        row.isSelectedState = true
        #expect(!row.isHoverHighlightVisible)

        row.isSelectedState = false
        #expect(row.isHoverHighlightVisible)

        row.setHovered(false)
        #expect(!row.isHoverHighlightVisible)
    }

    @Test("Sidebar glass selection indicator tracks the selected row and stays behind rows")
    func sidebarSelectionIndicatorTracksSelectedRow() throws {
        let controller = makeSettingsController(initialTab: .general)
        defer { controller.close() }
        let contentView = try #require(controller.window?.contentView)
        let outlineView = try #require(findViews(in: contentView, ofType: NSOutlineView.self).first)
        let indicator = try #require(findViews(in: contentView, ofType: SettingsSidebarSelectionView.self).first)

        controller.selectTab(.save)
        contentView.layoutSubtreeIfNeeded()
        let saveRect = outlineView.rect(ofRow: 2)
        #expect(saveRect.height > 0)
        #expect(abs(indicator.frame.midY - saveRect.midY) < 1)
        #expect(abs(indicator.frame.midX - saveRect.midX) < 1)
        #expect(outlineView.subviews.first === indicator)

        controller.selectTab(.general)
        contentView.layoutSubtreeIfNeeded()
        let generalRect = outlineView.rect(ofRow: 0)
        #expect(abs(indicator.frame.midY - generalRect.midY) < 1)
    }

    @Test("Sidebar does not cover native translucent/Liquid Glass backdrop with an opaque view")
    func sidebarHasNoOpaqueBackgroundOverlay() throws {
        let controller = makeSettingsController(initialTab: .general)
        defer { controller.close() }
        let splitVC = try #require(controller.window?.contentViewController as? NSSplitViewController)
        let sidebarVC = try #require(splitVC.splitViewItems.first?.viewController)
        let opaqueThemedViews = findViews(in: sidebarVC.view, ofType: SettingsThemedView.self)
        #expect(opaqueThemedViews.isEmpty)
    }

    @Test("Animation geometry respects AppKit anchorPoint (0, 0) instead of assuming UIKit center")
    func animationGeometryRespectsAnchorPoint() {
        let rect = CGRect(x: 10, y: 72, width: 192, height: 32)
        let appKitOrigin = SettingsAnimation.layerPosition(for: rect, anchorPoint: .zero)
        #expect(appKitOrigin == CGPoint(x: 10, y: 72))

        let centered = SettingsAnimation.layerPosition(for: rect, anchorPoint: CGPoint(x: 0.5, y: 0.5))
        #expect(centered == CGPoint(x: 106, y: 88))
    }

    @Test("macOS 26+ settings use genuine native Liquid Glass controls and NSGlassEffectView selection pill")
    func nativeLiquidGlassComponentsOnMacOS26() throws {
        guard #available(macOS 26.0, *) else { return }
        let controller = makeSettingsController(initialTab: .capturePin)
        defer { controller.close() }
        let contentView = try #require(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        let indicator = try #require(findViews(in: contentView, ofType: SettingsSidebarSelectionView.self).first)
        let glassViews = findViews(in: indicator, ofType: NSGlassEffectView.self)
        #expect(glassViews.count == 1)
        #expect(indicator.layer?.shadowOpacity == 0)

        let toggle = try #require(findViews(in: contentView, ofType: SettingsSwitch.self).first)
        #expect(hasNativeHostingView(in: toggle))
        #expect(toggle.prefersCompactControlSizeMetrics)
        #expect(toggle.intrinsicContentSize.width <= 36)

        let slider = try #require(findViews(in: contentView, ofType: SettingsSlider.self).first)
        #expect(hasNativeHostingView(in: slider))
        #expect(slider.prefersCompactControlSizeMetrics)

        let popup = try #require(findViews(in: contentView, ofType: SettingsPopUpButton.self).first)
        #expect(hasNativeHostingView(in: popup))
        #expect(popup.prefersCompactControlSizeMetrics)

        controller.selectTab(.save)
        contentView.layoutSubtreeIfNeeded()
        let borderedButton = try #require(
            findViews(in: contentView, ofType: SettingsButton.self).first { $0.usesNativeBezel }
        )
        #expect(hasNativeHostingView(in: borderedButton))
        #expect(borderedButton.prefersCompactControlSizeMetrics)
    }

    @Test("Sidebar row prepareForReuse clears stale hover and selection state")
    func sidebarRowPrepareForReuseClearsState() {
        let row = SettingsSidebarRowView(frame: NSRect(x: 0, y: 0, width: 180, height: 32))
        row.setHovered(true)
        #expect(row.isHoverHighlightVisible)

        row.prepareForReuse()
        #expect(!row.isHoverHighlightVisible)
        #expect(!row.isSelectedState)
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

    @Test("Detail controller rapid tab switch leaves returned pane frontmost and opaque")
    func detailControllerRapidSwitchBringsReturnedPaneToFront() {
        let detail = SettingsDetailViewController()
        let paneA = NSView()
        let paneB = NSView()
        let paneC = NSView()

        detail.showPane(paneA, title: "A", direction: 0)
        detail.showPane(paneB, title: "B", direction: 1)
        detail.showPane(paneC, title: "C", direction: 1)
        detail.showPane(paneA, title: "A", direction: -1)

        #expect(paneA.superview != nil)
        #expect(paneA.superview?.subviews.last === paneA)
        #expect(paneA.layer?.opacity == 1)
        #expect(paneB.superview == nil)
        #expect(paneC.superview == nil)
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

    private func hasNativeHostingView(in control: NSView) -> Bool {
        control.subviews.contains { String(describing: type(of: $0)).contains("HostingView") }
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

extension SettingsVisualRegressionTests {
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

    @Test("Sidebar controller does not retain its observed NSWindow across teardown")
    func sidebarControllerDoesNotRetainObservedWindow() {
        weak var weakWindow: NSWindow?
        weak var weakSidebar: SettingsSidebarViewController?

        autoreleasepool {
            let sidebar = SettingsSidebarViewController()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentViewController = sidebar
            sidebar.viewDidAppear()
            weakWindow = window
            weakSidebar = sidebar
            window.close()
        }

        #expect(weakWindow == nil)
        #expect(weakSidebar == nil)
    }

    @Test("Detail controller suppresses directional slide when direction is zero even on a visible window")
    func detailControllerDoesNotSlideOnZeroDirection() {
        let paneA = NSView()
        let paneB = NSView()

        #expect(!SettingsDetailViewController.shouldAnimateTransition(
            from: paneA,
            to: paneB,
            direction: 0,
            windowVisible: true,
            reduceMotion: false
        ))
        #expect(SettingsDetailViewController.shouldAnimateTransition(
            from: paneA,
            to: paneB,
            direction: 1,
            windowVisible: true,
            reduceMotion: false
        ))
        #expect(!SettingsDetailViewController.shouldAnimateTransition(
            from: paneA,
            to: paneA,
            direction: 1,
            windowVisible: true,
            reduceMotion: false
        ))
        #expect(!SettingsDetailViewController.shouldAnimateTransition(
            from: paneA,
            to: paneB,
            direction: 1,
            windowVisible: true,
            reduceMotion: true
        ))

        let detail = SettingsDetailViewController()
        detail.showPane(paneA, title: "General", direction: 0)
        detail.showPane(paneB, title: "General", direction: 0)
        #expect(paneA.superview == nil)
        #expect(paneB.superview != nil)
        #expect(paneB.layer?.animation(forKey: "paneEnter") == nil)
    }

    @Test("Detail controller ignores stale exit completion tokens and clears outgoingPane on non-animated return")
    func detailControllerIgnoresStaleExitCompletionToken() {
        let detail = SettingsDetailViewController()
        detail.transitionEnvironment = { (windowVisible: true, reduceMotion: false) }
        let paneA = NSView()
        let paneB = NSView()
        let paneC = NSView()

        // 1. A -> B (token 2) -> A (token 3) -> C (token 4): stale token 2 must not kill active token 4 exit on A.
        detail.showPane(paneA, title: "A", direction: 0)
        detail.showPane(paneB, title: "B", direction: 1)
        detail.showPane(paneA, title: "A", direction: -1)
        detail.showPane(paneC, title: "C", direction: 1)
        #expect(paneA.superview != nil)
        #expect(paneA.layer?.animation(forKey: "paneExit") != nil)

        detail.completePaneExit(paneA, token: 2)
        #expect(paneA.superview != nil)
        #expect(paneA.layer?.animation(forKey: "paneExit") != nil)

        detail.completePaneExit(paneA, token: 4)
        #expect(paneA.superview == nil)
        #expect(paneA.layer?.opacity == 1)

        // 2. C -> B (animated, outgoing=C) -> C (direction 0, non-animated) -> A (animated): C must animate out.
        detail.showPane(paneB, title: "B", direction: -1)
        detail.showPane(paneC, title: "C", direction: 0)
        detail.showPane(paneA, title: "A", direction: -1)
        #expect(paneC.superview != nil)
        #expect(paneC.layer?.animation(forKey: "paneExit") != nil)
        #expect(paneA.superview != nil)
        #expect(paneA.superview?.subviews.last === paneA)
    }

    @Test("Primary settings button applies native accent prominence")
    func primarySettingsButtonAppliesAccentStyling() {
        let primary = SettingsButton(title: "Save", style: .primary)
        #expect(primary.usesNativeBezel)
        if #available(macOS 26.0, *) {
            #expect(primary.tintProminence == .primary)
        } else {
            #expect(primary.bezelColor == .controlAccentColor)
        }
    }
}
