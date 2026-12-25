import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct CodeCardUIAndLifecycleTests {
    @Test("C2/H2: 重载更短代码后清空撤销栈避免闪退，且正常 Undo 同步文档与预览回调")
    func reloadClearsUndoAndUndoSyncsDocument() throws {
        let editor = CodeCardEditorView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = editor
        window.makeFirstResponder(editor.editorTextView)

        var emittedCodes: [String] = []
        editor.onDocumentChanged = { code, _, _, _, _ in
            emittedCodes.append(code)
        }

        let undoManager = try #require(editor.editorTextView.undoManager)
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        editor.editorTextView.insertText("hello world", replacementRange: NSRange(location: 0, length: 0))
        undoManager.endUndoGrouping()
        editor.editorTextView.breakUndoCoalescing()
        undoManager.beginUndoGrouping()
        editor.editorTextView.insertText("!!!", replacementRange: NSRange(location: 11, length: 0))
        undoManager.endUndoGrouping()
        #expect(editor.editorTextView.string == "hello world!!!")
        #expect(undoManager.canUndo == true)

        undoManager.undo()
        #expect(editor.editorTextView.string == "hello world")
        #expect(emittedCodes.last == "hello world")

        // 重载更短代码后撤销栈必须清空且 undo 不崩溃、不破坏文本
        editor.applyDocument(CodeCardDocument(code: "x", title: "short.swift", language: .swift))
        #expect(undoManager.canUndo == false)
        undoManager.undo()
        #expect(editor.editorTextView.string == "x")
    }

    @Test("H3/H4/M9: Gutter 滚动触发重绘、框选多行应用高亮且 CRLF 行选区精确")
    func gutterScrollDragAndCRLF() throws {
        let editor = CodeCardEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 220))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = editor
        window.layoutIfNeeded()

        let manyLines = (0 ..< 60).map { "line \($0)" }.joined(separator: "\n")
        editor.applyDocument(CodeCardDocument(code: manyLines))
        let gutter = try #require(editor.gutterRulerView)
        let scrollView = try #require(editor.editorTextView.enclosingScrollView)
        gutter.needsDisplay = false
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 180))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        #expect(gutter.needsDisplay == true)

        // CRLF 精确行选区
        editor.applyDocument(CodeCardDocument(code: "aaa\r\nbbb\r\nccc"))
        gutter.selectLines(from: 1, to: 1)
        #expect(editor.editorTextView.selectedRange() == NSRange(location: 5, length: 3))
        #expect(editor.selectedLineIndices() == [1])
    }

    @Test("H5/H6/M3: 应用 Diff 后隐藏 +/- 仍可见、clearAll 重置状态、未标记行清除全量与横幅重置")
    func diffControlsClearAndBannerReset() {
        let editor = CodeCardEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let patch = [
            "diff --git a/a.swift b/a.swift",
            "@@ -1,2 +1,2 @@",
            "-let old = 1",
            "+let new = 2"
        ].joined(separator: "\n")
        editor.applyDocument(CodeCardDocument(code: patch))
        #expect(!editor.diffBannerView.isHidden)
        editor.triggerDismissDiffBanner()
        #expect(editor.diffBannerView.isHidden)

        // 载入新 Diff 时 dismissedDiffBanner 必须重置
        let patchTwo = patch + "\n let ctx = 3"
        editor.applyDocument(CodeCardDocument(code: patchTwo))
        #expect(!editor.diffBannerView.isHidden)

        // 应用标记后横幅隐藏但隐藏 +/- 仍可交互
        editor.triggerApplyDetectedDiff()
        #expect(editor.diffBannerView.isHidden)
        #expect(!editor.hideDiffToggleButton.isHidden)
        #expect(editor.hideDiffToggleButton.isEnabled)

        // 光标停在未标记行 0 点清除应清空全量标记并同步开关
        editor.dimToggleButton.state = .on
        editor.editorTextView.setSelectedRange(NSRange(location: 0, length: 0))
        editor.triggerClearMarks()
        #expect(!editor.annotations.hasAnyFocusOrDiffMarks)
        #expect(!editor.annotations.hideDiffMarkers)
        #expect(editor.dimToggleButton.state == .off)
        #expect(editor.hideDiffToggleButton.state == .off)
    }

    @Test("H11/L2/M10: 默认字体 SFMono-Regular 始终可选中、padding 含 80pt、隐藏 ColorWell 自动反激活")
    func fontCatalogPaddingAndColorWellDeactivation() {
        let names = CodeCardFontCatalog.availableMonospaceFontNames()
        #expect(names.contains(CodeCardStyle.defaultFontName))

        let controls = CodeCardStyleControlsView(frame: NSRect(x: 0, y: 0, width: 520, height: 120))
        controls.applyStyle(.default)
        #expect(controls.fontPopup.selectedItem?.representedObject as? String == CodeCardStyle.defaultFontName)

        var style = CodeCardStyle.default
        style.padding = 80
        controls.applyStyle(style)
        #expect(controls.paddingControl.selectedItem?.representedObject as? String == "80")

        var styleChanges = 0
        controls.onStyleChanged = { _ in styleChanges += 1 }
        controls.selectBackgroundMode(index: 1) // solid
        controls.colorWell.activate(true)
        #expect(controls.colorWell.isActive)
        styleChanges = 0
        controls.selectBackgroundMode(index: 2) // transparent
        #expect(!controls.colorWell.isActive)
        #expect(controls.colorWell.isHidden)
        #expect(styleChanges == 1)
        controls.cleanup()
    }

    @Test("保留持久化的手动语言偏好，剪贴板重载传 nil 语言时不重置为 auto")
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
        #expect(controller.editorView.selectedLanguage == .python)
        controller.close()
    }

    @Test("H10/M11: 最小尺寸窗口控件不溢出、⌘W 关闭窗口且 IME 组合态阻止 ⌘↩ 复制")
    func layoutBoundsAndKeyboardShortcuts() throws {
        let suite = "PinSnapTests.CodeCardUI.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = CodeCardWindowController(preferencesStore: CodeCardPreferencesStore(defaults: defaults))
        let window = try #require(controller.window as? CodeCardWindow)
        window.setContentSize(window.minSize)
        window.layoutIfNeeded()
        #expect(controller.styleControlsView.fittingSize.width <= 470 + 1)
        #expect(controller.actionBarView.fittingSize.width <= 470 + 1)

        var copied = false
        window.onCopyShortcut = { copied = true }
        window.makeFirstResponder(controller.editorView.editorTextView)
        controller.editorView.editorTextView.setMarkedText(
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

        controller.editorView.editorTextView.unmarkText()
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
}
