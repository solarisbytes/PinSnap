import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct CodeCardUIAndLifecycleTests {
    @Test(
        "C2/H2: Reloading shorter code clears undo stack to avoid crashes; normal Undo syncs document"
    )
    func reloadClearsUndoAndUndoSyncsDocument() throws {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas
        window.makeFirstResponder(canvas.editorTextView)

        var emittedCodes: [String] = []
        canvas.onDocumentChanged = { doc, _ in
            emittedCodes.append(doc.code)
        }

        let undoManager = try #require(canvas.editorTextView.undoManager)
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        canvas.editorTextView.insertText("hello world", replacementRange: NSRange(location: 0, length: 0))
        undoManager.endUndoGrouping()
        canvas.editorTextView.breakUndoCoalescing()
        undoManager.beginUndoGrouping()
        canvas.editorTextView.insertText("!!!", replacementRange: NSRange(location: 11, length: 0))
        undoManager.endUndoGrouping()
        #expect(canvas.editorTextView.string == "hello world!!!")
        #expect(undoManager.canUndo == true)

        undoManager.undo()
        #expect(canvas.editorTextView.string == "hello world")
        #expect(emittedCodes.last == "hello world")

        // After reloading shorter code the undo stack must be cleared and undo must not crash or corrupt text
        canvas.applyDocument(CodeCardDocument(code: "x", title: "short.swift", language: .swift))
        #expect(undoManager.canUndo == false)
        undoManager.undo()
        #expect(canvas.editorTextView.string == "x")
    }

    @Test(
        "M9: Inline CRLF line selection is exact and style changes do not pollute undo stack"
    )
    func crlfSelectionAndUndoCleanliness() throws {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas
        window.layoutIfNeeded()

        canvas.applyDocument(CodeCardDocument(code: "aaa\r\nbbb\r\nccc"))
        canvas.editorTextView.selectLines(from: 1, to: 1)
        #expect(canvas.editorTextView.selectedRange() == NSRange(location: 5, length: 3))
        #expect(canvas.selectedLineIndices() == [1])

        let undoManager = try #require(canvas.editorTextView.undoManager)
        #expect(!undoManager.canUndo)
        var style = CodeCardStyle.default
        style.themeID = .xcodeLight
        style.fontSize = 18
        canvas.updateStyle(style)
        #expect(!undoManager.canUndo)
    }

    @Test(
        "H5/H6/M3: Diff banner resets on reload, apply hides banner, clear is scoped, clearAll resets"
    )
    func diffControlsClearAndBannerReset() {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        let patch = [
            "diff --git a/a.swift b/a.swift",
            "@@ -1,2 +1,2 @@",
            "-let old = 1",
            "+let new = 2"
        ].joined(separator: "\n")
        canvas.applyDocument(CodeCardDocument(code: patch))
        #expect(!canvas.diffBannerView.isHidden)
        canvas.triggerDismissDiffBanner()
        #expect(canvas.diffBannerView.isHidden)

        // dismissedDiffBanner must reset when loading a new diff
        let patchTwo = patch + "\n let ctx = 3"
        canvas.applyDocument(CodeCardDocument(code: patchTwo))
        #expect(!canvas.diffBannerView.isHidden)

        // Applying detected diff hides banner and marks added/removed lines
        canvas.triggerApplyDetectedDiff()
        #expect(canvas.diffBannerView.isHidden)
        #expect(canvas.annotations.hasAnyDiffLines)

        // Toggle highlight, blur, hideDiffMarkers, and dim via annotation actions
        canvas.applyAnnotationAction(.highlight, lines: [0])
        canvas.applyAnnotationAction(.blur, lines: [1])
        canvas.applyAnnotationAction(.toggleDimOthers)
        canvas.applyAnnotationAction(.toggleHideDiffMarkers)
        #expect(canvas.annotations.highlightedLines == [0])
        #expect(canvas.annotations.blurredLines == [1])
        #expect(canvas.annotations.dimUnfocusedLines)
        #expect(canvas.annotations.hideDiffMarkers)

        // Scoped clear on an unmarked line must NOT wipe marks on other lines
        canvas.applyAnnotationAction(.clear, lines: [4])
        #expect(canvas.annotations.highlightedLines == [0])
        #expect(canvas.annotations.hasAnyDiffLines)

        // Removing all diff lines auto-resets hideDiffMarkers
        canvas.applyAnnotationAction(.clear, lines: [2, 3])
        #expect(!canvas.annotations.hasAnyDiffLines)
        #expect(!canvas.annotations.hideDiffMarkers)

        // Explicit clearAll resets everything
        canvas.triggerClearAllMarks()
        #expect(!canvas.annotations.hasAnyFocusOrDiffMarks)
        #expect(!canvas.annotations.dimUnfocusedLines)
    }

    @Test(
        "F1: dimUnfocusedLines matches between preview helper and offline export for diff/blur/highlight mixes"
    )
    func dimSemanticsMatchBetweenPreviewAndExport() {
        let code = "line0\nline1\nline2\nline3"
        var diffOnly = CodeLineAnnotations()
        diffOnly.diffAddedLines = [1]
        diffOnly.dimUnfocusedLines = true
        #expect(diffOnly.shouldDimOtherLines)
        #expect(!diffOnly.isFocused(line: 0))
        #expect(diffOnly.isFocused(line: 1))
        let diffMetrics = CodeCardLayout.compute(
            document: CodeCardDocument(code: code, language: .plainText, annotations: diffOnly)
        )
        #expect(diffMetrics.visualLines[0].opacity < 1.0)
        #expect(diffMetrics.visualLines[1].opacity == 1.0)

        var mixed = CodeLineAnnotations()
        mixed.highlightedLines = [0]
        mixed.blurredLines = [2]
        mixed.diffRemovedLines = [3]
        mixed.dimUnfocusedLines = true
        let mixedMetrics = CodeCardLayout.compute(
            document: CodeCardDocument(code: code, language: .plainText, annotations: mixed)
        )
        #expect(mixedMetrics.visualLines[0].opacity == 1.0)
        #expect(mixedMetrics.visualLines[1].opacity < 1.0)
        #expect(mixedMetrics.visualLines[2].opacity == 1.0)
        #expect(mixedMetrics.visualLines[3].opacity == 1.0)
    }

    @Test("F2: Active IME marked text prevents annotation shift and document change emission")
    func imeMarkedTextDefersCodeSync() {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        canvas.applyDocument(CodeCardDocument(code: "let a = 1"))
        var emissions = 0
        canvas.onDocumentChanged = { _, _ in emissions += 1 }

        canvas.editorTextView.setMarkedText(
            "zhong",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: 9, length: 0)
        )
        canvas.syncCodeIfChanged(deferVisualUpdate: true)
        #expect(emissions == 0)

        canvas.editorTextView.unmarkText()
        canvas.syncCodeIfChanged()
        #expect(emissions == 1)
    }

    @Test(
        "H11/L2/M10/F5: Default font selectable, 48pt default selected, transient popover close deactivates ColorWell"
    )
    func fontCatalogPaddingAndColorWellDeactivation() {
        let names = CodeCardFontCatalog.availableMonospaceFontNames()
        #expect(names.contains(CodeCardStyle.defaultFontName))

        let dock = CodeCardDockView(frame: NSRect(x: 0, y: 0, width: 640, height: 42))
        dock.apply(style: .default, language: .auto, resolvedLanguage: .auto, annotations: CodeLineAnnotations())
        #expect(dock.fontPopup.selectedItem?.representedObject as? String == CodeCardStyle.defaultFontName)
        #expect(dock.paddingControl.selectedSegment == 2) // default 48pt

        var style = CodeCardStyle.default
        style.padding = 80
        dock.apply(style: style, language: .auto, resolvedLanguage: .auto, annotations: CodeLineAnnotations())
        #expect(dock.paddingPopup.selectedItem?.representedObject as? String == "80")

        var solidStyle = CodeCardStyle.default
        solidStyle.backgroundStyle = .solid(hex: "#112233")
        dock.apply(style: solidStyle, language: .auto, resolvedLanguage: .auto, annotations: CodeLineAnnotations())
        var lastEmittedStyle: CodeCardStyle?
        var styleChanges = 0
        dock.onStyleChanged = { updated in
            styleChanges += 1
            lastEmittedStyle = updated
        }
        dock.backgroundPopoverController.selectBackgroundMode(index: 1) // solid
        dock.colorWell.activate(true)
        #expect(dock.colorWell.isActive)

        // Simulating transient popover close must deactivate colorWell
        dock.popoverDidClose(Notification(name: NSPopover.didCloseNotification, object: dock.backgroundPopover))
        #expect(!dock.colorWell.isActive)

        dock.colorWell.activate(true)
        styleChanges = 0
        dock.backgroundPopoverController.selectBackgroundMode(index: 2) // transparent
        #expect(!dock.colorWell.isActive)
        #expect(styleChanges == 1)

        // Switching back to solid restores the last selected color
        dock.backgroundPopoverController.selectBackgroundMode(index: 1)
        #expect(lastEmittedStyle?.backgroundStyle == .solid(hex: "#112233"))
        dock.cleanup()
    }

    @Test("Traffic lights toggle updates canvas visibility")
    func trafficLightsToggleUpdatesCanvas() {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        var style = CodeCardStyle.default
        style.showTrafficLights = true
        canvas.applyDocument(CodeCardDocument(code: "let a = 1", style: style))
        #expect(!canvas.trafficLightsView.isHidden)

        style.showTrafficLights = false
        canvas.updateStyle(style)
        #expect(canvas.trafficLightsView.isHidden)
    }

    @Test("Persisted manual language preference is retained and a nil clipboard reload language does not reset to auto")
    func manualLanguagePreferenceSurvivesNilLanguageReload() throws {
        let suite = "PinSnapTests.CodeCardLang.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CodeCardPreferencesStore(defaults: defaults)
        var style = CodeCardStyle.default
        style.lastManualLanguage = .python
        store.save(style)

        let controller = CodeCardWindowController(preferencesStore: store)
        controller.showWindowAndActivate(code: "def greet():\n    return 1", title: "", language: nil)
        #expect(controller.canvasView.selectedLanguage == .python)
        controller.close()
    }

    @Test(
        "H10/M11: Minimum-size window dock fits cleanly, ⌘W closes, IME composition blocks ⌘↩ copy"
    )
    func layoutBoundsAndKeyboardShortcuts() throws {
        let suite = "PinSnapTests.CodeCardUI.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = CodeCardWindowController(preferencesStore: CodeCardPreferencesStore(defaults: defaults))
        let window = try #require(controller.window as? CodeCardWindow)
        window.setContentSize(window.minSize)
        window.layoutIfNeeded()
        #expect(controller.dockView.fittingSize.width <= window.minSize.width - 12)

        var copied = false
        window.onCopyShortcut = { copied = true }
        window.makeFirstResponder(controller.canvasView.editorTextView)
        controller.canvasView.editorTextView.setMarkedText(
            "zhong",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )
        let cmdReturn = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: UInt16(kVK_Return)
        ))
        _ = window.performKeyEquivalent(with: cmdReturn)
        #expect(!copied)

        controller.canvasView.editorTextView.unmarkText()
        var closed = false
        controller.onClose = { closed = true }
        let cmdW = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "w",
            charactersIgnoringModifiers: "w",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_W)
        ))
        #expect(window.performKeyEquivalent(with: cmdW))
        #expect(closed)
    }

    @Test("Context menu includes line highlight, blur, diff, dim, and clear actions")
    func contextMenuContainsAnnotationItems() {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        canvas.applyDocument(CodeCardDocument(code: "let a = 1\nlet b = 2"))
        let menu = canvas.editorTextView.contextMenuProvider?([0])
        let titles = menu?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? []
        #expect(titles.contains(L10n.tr("codeCard.line.highlight")))
        #expect(titles.contains(L10n.tr("codeCard.line.blur")))
        #expect(titles.contains(L10n.tr("codeCard.diff.add")))
        #expect(titles.contains(L10n.tr("codeCard.diff.remove")))
        #expect(titles.contains(L10n.tr("codeCard.line.dimOthers")))
        #expect(titles.contains(L10n.tr("codeCard.line.clear")))
    }

    @Test("N1/N3: Gutter draw ignores empty glyph range safely and clearing text resets hideDiffMarkers")
    func gutterEmptyGlyphRangeAndEmptyTextResetsHideDiff() {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        canvas.applyDocument(CodeCardDocument(code: "let a = 1\n"))
        canvas.layoutSubtreeIfNeeded()
        // Drawing strictly below text glyphs must not throw NSRangeException
        let image = NSImage(size: NSSize(width: 60, height: 200))
        image.lockFocus()
        canvas.gutterView.draw(NSRect(x: 0, y: 120, width: 60, height: 60))
        image.unlockFocus()

        var marks = CodeLineAnnotations()
        marks.diffAddedLines = [0]
        marks.hideDiffMarkers = true
        marks.adjustForTextEdit(oldText: "+let a = 1", newText: "")
        #expect(!marks.hasAnyDiffLines)
        #expect(!marks.hideDiffMarkers)
    }
}

extension CodeCardUIAndLifecycleTests {
    @Test("Dock popovers stay synchronized so cornerRadius and padding/theme changes never revert")
    func dockPopoversStaySynchronizedAcrossStyleEdits() throws {
        let dock = CodeCardDockView(frame: NSRect(x: 0, y: 0, width: 640, height: 42))
        defer { dock.cleanup() }
        var latestStyle: CodeCardStyle = .default
        dock.onStyleChanged = { latestStyle = $0 }

        // Change cornerRadius in More popover, then mutate background in Background popover.
        let morePopup = dock.morePopoverController.cornerRadiusPopup
        let zeroItem = try #require(morePopup.itemArray.first { ($0.representedObject as? String) == "0" })
        morePopup.select(zeroItem)
        if let action = morePopup.action, let target = morePopup.target {
            NSApp.sendAction(action, to: target, from: morePopup)
        }
        #expect(latestStyle.cornerRadius == 0)

        dock.backgroundPopoverController.selectBackgroundMode(index: 1) // solid
        #expect(latestStyle.backgroundStyle == .solid(hex: CodeCardBackgroundStyle.defaultSolidHex))
        #expect(latestStyle.cornerRadius == 0)

        // Reverse direction: change padding on dock, then change cornerRadius in More popover.
        dock.paddingControl.selectedSegment = 0 // 16pt
        dock.paddingSegmentChanged()
        #expect(latestStyle.padding == 16)

        let sixteenItem = try #require(morePopup.itemArray.first { ($0.representedObject as? String) == "16" })
        morePopup.select(sixteenItem)
        if let action = morePopup.action, let target = morePopup.target {
            NSApp.sendAction(action, to: target, from: morePopup)
        }
        #expect(latestStyle.cornerRadius == 16)
        #expect(latestStyle.padding == 16)
        #expect(latestStyle.backgroundStyle == .solid(hex: CodeCardBackgroundStyle.defaultSolidHex))
    }
}
