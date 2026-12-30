import AppKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct CodeCardDockAndResizeTests {
    @Test("Dock switches toggle background, dark mode, line numbers, and followTheme stays synced")
    func dockSwitchesAndMoreDotsSwitchWork() throws {
        let dock = CodeCardDockView(frame: NSRect(x: 0, y: 0, width: 820, height: 56))
        defer { dock.cleanup() }
        var latestStyle: CodeCardStyle = .default
        dock.onStyleChanged = { latestStyle = $0 }

        var initial = CodeCardStyle.default
        initial.backgroundStyle = .gradient(.ocean)
        initial.themeID = .xcodeDark
        initial.windowChromeStyle = .followTheme
        dock.apply(style: initial, language: .auto, resolvedLanguage: .auto, annotations: CodeLineAnnotations())

        #expect(dock.backgroundSwitch.state == .on)
        #expect(dock.darkModeSwitch.state == .on)
        #expect(dock.lineNumbersSwitch.state == .on)
        #expect(dock.morePopoverController.trafficLightsSwitch.state == .on)

        // Switching to a light theme under .followTheme must sync darkModeSwitch to .off immediately
        let lightItem = try #require(
            dock.themePopup.itemArray.first { ($0.representedObject as? String) == CodeCardThemeID.xcodeLight.rawValue }
        )
        dock.themePopup.select(lightItem)
        dock.themeChanged()
        #expect(latestStyle.themeID == .xcodeLight)
        #expect(dock.darkModeSwitch.state == .off)

        // Turning background switch off sets .transparent; turning it back on restores .gradient(.ocean)
        dock.backgroundSwitch.state = .off
        dock.backgroundSwitchChanged()
        #expect(latestStyle.backgroundStyle == .transparent)
        #expect(dock.bgSwatchButton.alphaValue < 1.0)

        dock.backgroundSwitch.state = .on
        dock.backgroundSwitchChanged()
        #expect(latestStyle.backgroundStyle == .gradient(.ocean))
        #expect(dock.bgSwatchButton.alphaValue == 1.0)

        // Selecting transparent from the popover syncs the switch to off
        dock.backgroundPopoverController.selectBackgroundMode(index: 2)
        #expect(dock.backgroundSwitch.state == .off)

        // Dark mode switch toggles .dark / .light
        dock.darkModeSwitch.state = .on
        dock.darkModeSwitchChanged()
        #expect(latestStyle.windowChromeStyle == .dark)
        dock.darkModeSwitch.state = .off
        dock.darkModeSwitchChanged()
        #expect(latestStyle.windowChromeStyle == .light)

        // Line numbers switch toggles showLineNumbers from outer dock
        dock.lineNumbersSwitch.state = .off
        dock.lineNumbersSwitchChanged()
        #expect(latestStyle.showLineNumbers == false)

        // Traffic lights switch inside More popover toggles showTrafficLights
        let dotsSwitch = dock.morePopoverController.trafficLightsSwitch
        dotsSwitch.state = .off
        if let action = dotsSwitch.action, let target = dotsSwitch.target {
            NSApp.sendAction(action, to: target, from: dotsSwitch)
        }
        #expect(latestStyle.showTrafficLights == false)
    }

    @Test("Language popup shows detected language before Auto marker and keeps manual languages bare")
    func languagePopupAutoDetectedTitleFormat() {
        let dock = CodeCardDockView(frame: NSRect(x: 0, y: 0, width: 820, height: 56))
        defer { dock.cleanup() }

        dock.apply(style: .default, language: .auto, resolvedLanguage: .rust, annotations: CodeLineAnnotations())
        #expect(dock.languagePopup.item(at: 0)?
            .title == "\(CodeLanguage.rust.displayName) (\(CodeLanguage.auto.displayName))")

        dock.apply(style: .default, language: .auto, resolvedLanguage: .plainText, annotations: CodeLineAnnotations())
        #expect(dock.languagePopup.item(at: 0)?.title == CodeLanguage.auto.displayName)

        dock.apply(style: .default, language: .swift, resolvedLanguage: .swift, annotations: CodeLineAnnotations())
        #expect(dock.languagePopup.item(at: 0)?.title == CodeLanguage.auto.displayName)
        #expect(dock.languagePopup.selectedItem?.title == CodeLanguage.swift.displayName)
    }

    @Test("Auto clipboard reload clears a persisted manual language and re-detects the snippet")
    func autoClipboardReloadRestoresDetection() throws {
        let suite = "PinSnapTests.CodeCardLangAuto.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CodeCardPreferencesStore(defaults: defaults)
        var style = CodeCardStyle.default
        style.lastManualLanguage = .swift
        store.save(style)

        let controller = CodeCardWindowController(preferencesStore: store)
        let rust = "pub fn main() {\n    let mut val = 1;\n    println!(\"{}\", val);\n}"
        controller.showWindowAndActivate(code: rust, title: "", language: .auto)
        #expect(controller.canvasView.selectedLanguage == .auto)
        #expect(controller.canvasView.currentDocument.resolvedLanguage == .rust)
        controller.close()
    }

    @Test("More popover removes stale custom width item immediately when switching back to preset")
    func morePopoverRemovesStaleCustomWidthItem() throws {
        let dock = CodeCardDockView(frame: NSRect(x: 0, y: 0, width: 820, height: 56))
        defer { dock.cleanup() }
        var latestStyle: CodeCardStyle = .default
        dock.onStyleChanged = { latestStyle = $0 }

        var custom = CodeCardStyle.default
        custom.customCardWidth = 700
        dock.apply(style: custom, language: .auto, resolvedLanguage: .auto, annotations: CodeLineAnnotations())

        let widthPopup = dock.morePopoverController.widthModePopup
        #expect(widthPopup.itemArray.contains { $0.tag == CodeCardMorePopoverController.customWidthItemTag })

        let mediumItem = try #require(
            widthPopup.itemArray.first { ($0.representedObject as? String) == CodeCardWidthMode.medium.rawValue }
        )
        widthPopup.select(mediumItem)
        if let action = widthPopup.action, let target = widthPopup.target {
            NSApp.sendAction(action, to: target, from: widthPopup)
        }
        #expect(latestStyle.widthMode == .medium)
        #expect(latestStyle.customCardWidth == nil)
        #expect(!widthPopup.itemArray.contains { $0.tag == CodeCardMorePopoverController.customWidthItemTag })
    }

    @Test("Background switch preserves prior gradient and solid styles across cold launch after transparent")
    func backgroundRestoreSurvivesColdLaunch() throws {
        let suite = "PinSnapTests.CodeCardBgRestore.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CodeCardPreferencesStore(defaults: defaults)
        var oceanStyle = CodeCardStyle.default
        oceanStyle.backgroundStyle = .gradient(.ocean)
        store.save(oceanStyle)
        oceanStyle.backgroundStyle = .transparent
        store.save(oceanStyle)

        let controller1 = CodeCardWindowController(preferencesStore: store)
        #expect(controller1.dockView.backgroundSwitch.state == .off)
        #expect(controller1.dockView.lastNonTransparentBackgroundStyle == .gradient(.ocean))
        controller1.close()

        var solidStyle = CodeCardStyle.default
        solidStyle.backgroundStyle = .solid(hex: "#112233")
        store.save(solidStyle)
        solidStyle.backgroundStyle = .transparent
        store.save(solidStyle)

        let controller2 = CodeCardWindowController(preferencesStore: store)
        #expect(controller2.dockView.lastNonTransparentBackgroundStyle == .solid(hex: "#112233"))
        controller2.close()
    }

    @Test("Legacy gradient preferences migrate back to the selected gradient preset")
    func legacyGradientPreferencesMigrate() throws {
        let suite = "PinSnapTests.CodeCardLegacyGradient.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("gradient", forKey: "codeCard.backgroundMode")
        defaults.set("ocean", forKey: "codeCard.gradientPreset")
        let store = CodeCardPreferencesStore(defaults: defaults)
        #expect(store.load().backgroundStyle == .gradient(.ocean))
        #expect(store.loadLastNonTransparentBackgroundStyle() == .gradient(.ocean))

        defaults.set("transparent", forKey: "codeCard.backgroundMode")
        defaults.set("gradient", forKey: "codeCard.lastNonTransparentBackgroundMode")
        defaults.set("emerald", forKey: "codeCard.gradientPreset")
        #expect(store.load().backgroundStyle == .transparent)
        #expect(store.loadLastNonTransparentBackgroundStyle() == .gradient(.emerald))

        // A v0.6 solid preference recorded after transparent must win over stale legacy gradient keys.
        defaults.set("#112233", forKey: "codeCard.lastNonTransparentSolidHex")
        #expect(store.loadLastNonTransparentBackgroundStyle() == .solid(hex: "#112233"))
    }

    @Test("Dock fits within window minimum width in both English and Simplified Chinese")
    func dockFitsMinWindowInBothLocales() throws {
        let previous = L10n.overrideLanguage
        defer { L10n.overrideLanguage = previous }

        for language in [AppLanguage.en, AppLanguage.zhHans] {
            L10n.overrideLanguage = language
            let suite = "PinSnapTests.CodeCardLocale.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }

            let controller = CodeCardWindowController(preferencesStore: CodeCardPreferencesStore(defaults: defaults))
            let window = try #require(controller.window)
            window.setContentSize(window.minSize)
            window.layoutIfNeeded()
            #expect(
                controller.dockView.fittingSize.width <= window.minSize.width - 12,
                "Dock width \(controller.dockView.fittingSize.width) exceeds budget in \(language.rawValue)"
            )
            controller.close()
        }
    }
}

extension CodeCardDockAndResizeTests {
    @Test("Custom card width sanitizes invalid persistence values, matches export pixels, and persists")
    func canvasManualResizeAndPersistence() throws {
        let suite = "PinSnapTests.CodeCardResize.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(CodeCardStyle.sanitizedCustomCardWidth(.nan) == nil)
        #expect(CodeCardStyle.sanitizedCustomCardWidth(.infinity) == nil)
        #expect(CodeCardStyle.sanitizedCustomCardWidth(-10) == nil)
        #expect(CodeCardStyle.sanitizedCustomCardWidth(0) == nil)

        defaults.set("not-a-number", forKey: "codeCard.customCardWidth")
        let store = CodeCardPreferencesStore(defaults: defaults)
        #expect(store.load().customCardWidth == nil)

        defaults.set(true, forKey: "codeCard.customCardWidth")
        #expect(store.load().customCardWidth == nil)

        var customWidthStyle = CodeCardStyle.default
        customWidthStyle.widthMode = .compact
        customWidthStyle.customCardWidth = 740
        let render = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(code: "let x = 1", style: customWidthStyle),
            scale: 2.0
        ))
        let margin = CodeCardLayout.canvasOuterMargin(for: customWidthStyle)
        #expect(render.image.width == Int(((740 + margin * 2) * 2.0).rounded()))

        customWidthStyle.customCardWidth = 100
        let clampedLow = CodeCardLayout.compute(
            document: CodeCardDocument(code: "let x = 1", style: customWidthStyle)
        )
        #expect(clampedLow.cardRect.width == CodeCardStyle.minCustomCardWidth)

        var style = CodeCardStyle.default
        style.customCardWidth = 640
        store.save(style)
        #expect(store.load().customCardWidth == 640)

        style.customCardWidth = nil
        store.save(style)
        #expect(store.load().customCardWidth == nil)
    }

    @Test("Resize handle skips single/double-click commits and tracks pointer 1:1 past viewport width")
    func resizeHandleMouseInteractionsAndOverflowTracking() throws {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 920, height: 600))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas
        var initial = CodeCardStyle.default
        initial.widthMode = .auto
        initial.customCardWidth = nil
        canvas.applyDocument(CodeCardDocument(code: "let a = 1", style: initial))
        window.layoutIfNeeded()

        var committed: [CodeCardStyle] = []
        canvas.onStyleCommitted = { committed.append($0) }

        let rightHandle = canvas.rightResizeHandle
        try assertHandleClickDoesNotCommit(rightHandle, in: window, committedCount: { committed.count })

        // Start from 760pt (near viewport overflow on 920pt window) and drag right +80pt
        canvas.resizeCardWidth(to: 760, commit: false)
        window.layoutIfNeeded()
        try assertDragTracks1To1(rightHandle, deltaX: 80, in: window, scrollView: canvas.scrollView)
        #expect(committed.count == 1)
        #expect(committed.last?.customCardWidth == 920)

        // Left handle dragging outward by -40pt tracks 1:1 on screen as well
        try assertDragTracks1To1(canvas.leftResizeHandle, deltaX: -40, in: window, scrollView: canvas.scrollView)
        #expect(committed.count == 2)
        #expect(committed.last?.customCardWidth == 1000)

        // Reset clears custom width and commits once
        canvas.resetCustomCardWidth()
        #expect(committed.count == 3)
        #expect(committed.last?.customCardWidth == nil)
    }

    private func assertHandleClickDoesNotCommit(
        _ handle: CodeCardResizeHandleView,
        in window: NSWindow,
        committedCount: () -> Int
    ) throws {
        try handle.mouseDown(with: makeMouseEvent(type: .leftMouseDown, locationX: 500, clickCount: 1, in: window))
        try handle.mouseUp(with: makeMouseEvent(type: .leftMouseUp, locationX: 500, clickCount: 1, in: window))
        #expect(committedCount() == 0)
        try handle.mouseDown(with: makeMouseEvent(type: .leftMouseDown, locationX: 500, clickCount: 2, in: window))
        #expect(committedCount() == 0)
    }

    private func assertDragTracks1To1(
        _ handle: CodeCardResizeHandleView,
        deltaX: CGFloat,
        in window: NSWindow,
        scrollView: NSScrollView
    ) throws {
        let startX: CGFloat = handle.side == .right ? 500 : 200
        let edge: (NSRect) -> CGFloat = handle.side == .right ? { $0.minX } : { $0.maxX }
        let startScreenX = edge(handle.frame) - scrollView.contentView.bounds.origin.x
        try handle.mouseDown(with: makeMouseEvent(type: .leftMouseDown, locationX: startX, clickCount: 1, in: window))
        try handle.mouseDragged(with: makeMouseEvent(
            type: .leftMouseDragged,
            locationX: startX + deltaX,
            clickCount: 1,
            in: window
        ))
        let endScreenX = edge(handle.frame) - scrollView.contentView.bounds.origin.x
        #expect(abs((endScreenX - startScreenX) - deltaX) <= 1.5)
        try handle.mouseUp(with: makeMouseEvent(
            type: .leftMouseUp,
            locationX: startX + deltaX,
            clickCount: 1,
            in: window
        ))
    }

    private func makeMouseEvent(
        type: NSEvent.EventType,
        locationX: CGFloat,
        clickCount: Int,
        in window: NSWindow
    ) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type,
            location: NSPoint(x: locationX, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: 1.0
        ))
    }
}
