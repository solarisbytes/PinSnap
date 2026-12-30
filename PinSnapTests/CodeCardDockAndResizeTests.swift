import AppKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct CodeCardDockAndResizeTests {
    @Test("Dock switches toggle background, theme, and line numbers")
    func dockSwitchesAndMoreDotsSwitchWork() throws {
        let dock = CodeCardDockView(frame: NSRect(x: 0, y: 0, width: 820, height: 56))
        defer { dock.cleanup() }
        var latestStyle: CodeCardStyle = .default
        dock.onStyleChanged = { latestStyle = $0 }

        var initial = CodeCardStyle.default
        initial.backgroundStyle = .solid(hex: "#112233")
        initial.themeID = .xcodeDark
        dock.apply(style: initial, language: .auto, resolvedLanguage: .auto, annotations: CodeLineAnnotations())

        #expect(dock.lineNumbersSwitch.state == .on)

        let lightItem = try #require(
            dock.themePopup.itemArray.first { ($0.representedObject as? String) == CodeCardThemeID.xcodeLight.rawValue }
        )
        dock.themePopup.select(lightItem)
        dock.themeChanged()
        #expect(latestStyle.themeID == .xcodeLight)

        dock.backgroundPopoverController.selectBackgroundMode(index: 1)
        #expect(latestStyle.backgroundStyle == .transparent)

        dock.backgroundPopoverController.selectBackgroundMode(index: 0)
        #expect(latestStyle.backgroundStyle == .solid(hex: "#112233"))

        dock.lineNumbersSwitch.state = .off
        dock.lineNumbersSwitchChanged()
        #expect(latestStyle.showLineNumbers == false)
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

    @Test("Background style preserves the last solid color across cold launch after transparent")
    func backgroundRestoreSurvivesColdLaunch() throws {
        let suite = "PinSnapTests.CodeCardBgRestore.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CodeCardPreferencesStore(defaults: defaults)
        var solidStyle = CodeCardStyle.default
        solidStyle.backgroundStyle = .solid(hex: "#112233")
        store.save(solidStyle)
        solidStyle.backgroundStyle = .transparent
        store.save(solidStyle)

        let controller = CodeCardWindowController(preferencesStore: store)
        #expect(controller.dockView.lastNonTransparentBackgroundStyle == .solid(hex: "#112233"))
        var restored: CodeCardStyle?
        controller.dockView.onStyleChanged = { restored = $0 }
        controller.dockView.backgroundPopoverController.selectBackgroundMode(index: 0)
        #expect(restored?.backgroundStyle == .solid(hex: "#112233"))
        controller.close()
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
