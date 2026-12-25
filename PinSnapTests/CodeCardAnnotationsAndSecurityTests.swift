import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PinSnap
import Testing

struct CodeCardAnnotationsAndSecurityTests {
    @Test("编辑代码增删行时高亮、模糊与 Diff 行索引同步平移且不漂移")
    func annotationIndexShiftingOnEdits() {
        var marks = CodeLineAnnotations()
        marks.highlightedLines = [1]
        marks.blurredLines = [2]
        marks.diffAddedLines = [3]

        let initial = "l0\nl1\nl2\nl3\nl4"
        // 在最前面插入一行
        let insertedBefore = "newTop\nl0\nl1\nl2\nl3\nl4"
        marks.adjustForTextEdit(oldText: initial, newText: insertedBefore)
        #expect(marks.highlightedLines == [2])
        #expect(marks.blurredLines == [3])
        #expect(marks.diffAddedLines == [4])

        // 在末尾追加一行，不应影响已有标记
        let appended = insertedBefore + "\nfooter"
        marks.adjustForTextEdit(oldText: insertedBefore, newText: appended)
        #expect(marks.highlightedLines == [2])
        #expect(marks.blurredLines == [3])
        #expect(marks.diffAddedLines == [4])

        // 删除第 0 行，后续行索引整体上移
        let removedTop = "l0\nl1\nl2\nl3\nl4\nfooter"
        marks.adjustForTextEdit(oldText: appended, newText: removedTop)
        #expect(marks.highlightedLines == [1])
        #expect(marks.blurredLines == [2])
        #expect(marks.diffAddedLines == [3])

        // 清空全部文本，清空所有标记
        marks.adjustForTextEdit(oldText: removedTop, newText: "")
        #expect(!marks.hasAnyFocusOrDiffMarks)
    }

    @Test("Git Diff 自动识别忽略 +++/--- 头并正确提取新增删除行")
    func gitDiffDetection() {
        let patch = [
            "diff --git a/main.swift b/main.swift",
            "--- a/main.swift",
            "+++ b/main.swift",
            "@@ -1,2 +1,2 @@",
            "-let oldVal = 1",
            "+let newVal = 2",
            " display(newVal)"
        ].joined(separator: "\n")
        #expect(CodeCardDiffDetector.looksLikeGitDiff(patch))
        let detected = CodeCardDiffDetector.detectDiffLines(in: patch)
        #expect(detected.removed == [4])
        #expect(detected.added == [5])

        let normalCode = "func add(a: Int, b: Int) -> Int {\n    return a + b\n}"
        #expect(!CodeCardDiffDetector.looksLikeGitDiff(normalCode))
    }

    @Test("外部源码文件加载校验体积上限、二进制内容、非法编码、符号链接与目录")
    func fileLoaderSecurityBoundaries() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapCodeCardTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let validURL = tempDir.appendingPathComponent("hello.swift")
        try "let greeting = \"hi\"\n".write(to: validURL, atomically: true, encoding: .utf8)
        #expect(CodeCardFileLoader.isSupportedSourceFile(validURL))
        let validResult = CodeCardFileLoader.loadSourceFile(at: validURL)
        if case let .success(loaded) = validResult {
            #expect(loaded.filename == "hello.swift")
            #expect(loaded.detectedLanguage == .swift)
            #expect(loaded.code == "let greeting = \"hi\"\n")
        } else {
            Issue.record("合法 Swift 文件应成功载入")
        }

        let imageURL = tempDir.appendingPathComponent("shot.png")
        #expect(!CodeCardFileLoader.isSupportedSourceFile(imageURL))

        let linkURL = tempDir.appendingPathComponent("link.swift")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: validURL)
        #expect(CodeCardFileLoader.loadSourceFile(at: linkURL) == .failure(.symlinkRejected))

        #expect(CodeCardFileLoader.loadSourceFile(at: tempDir) == .failure(.notRegularFile))

        let bigURL = tempDir.appendingPathComponent("big.txt")
        let bigData = Data(repeating: 0x61, count: CodeCardFileLoader.maxSourceFileBytes + 1)
        try bigData.write(to: bigURL)
        #expect(CodeCardFileLoader.loadSourceFile(at: bigURL) == .failure(.fileTooLarge))

        let binaryURL = tempDir.appendingPathComponent("bin.txt")
        try Data([0x41, 0x00, 0x42, 0x43]).write(to: binaryURL)
        #expect(CodeCardFileLoader.loadSourceFile(at: binaryURL) == .failure(.binaryFileRejected))

        let badUTF8URL = tempDir.appendingPathComponent("bad.txt")
        try Data([0xFF, 0xFE, 0xFA]).write(to: badUTF8URL)
        #expect(CodeCardFileLoader.loadSourceFile(at: badUTF8URL) == .failure(.invalidEncoding))

        let remoteURL = try #require(URL(string: "https://example.com/a.swift"))
        #expect(CodeCardFileLoader.loadSourceFile(at: remoteURL) == .failure(.notFileURL))
    }

    @MainActor
    @Test("CodeCardPreferencesStore 持久化并归一化异常参数")
    func preferencesStorePersistence() throws {
        let suite = "PinSnapTests.CodeCardPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CodeCardPreferencesStore(defaults: defaults)
        var style = CodeCardStyle.default
        style.themeID = .tokyoNight
        style.backgroundStyle = .solid(hex: "#112233")
        style.windowChromeStyle = .light
        style.showTrafficLights = false
        style.padding = 200
        style.fontSize = 6
        style.showLineNumbers = false
        style.widthMode = .wide
        style.tabWidth = 2
        style.exportScale = .threeX
        style.lastManualLanguage = .rust
        store.save(style)

        let reloaded = store.load()
        #expect(reloaded.themeID == .tokyoNight)
        #expect(reloaded.backgroundStyle == .solid(hex: "#112233"))
        #expect(reloaded.windowChromeStyle == .light)
        #expect(reloaded.showTrafficLights == false)
        #expect(reloaded.padding == CodeCardStyle.maxPadding)
        #expect(reloaded.fontSize == CodeCardStyle.minFontSize)
        #expect(reloaded.showLineNumbers == false)
        #expect(reloaded.widthMode == .wide)
        #expect(reloaded.tabWidth == 2)
        #expect(reloaded.exportScale == .threeX)
        #expect(reloaded.lastManualLanguage == .rust)
    }

    @MainActor
    @Test("文本与富文本贴图右键菜单包含美化入口且触发后保留原贴图")
    func textAndRichTextPinBeautifyActionPreservesPin() {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        var emittedTexts: [String] = []
        manager.onBeautifyCodeText = { emittedTexts.append($0) }

        let textPin = manager.addPin(
            content: .text("let fromText = 1"),
            frame: CGRect(x: 100, y: 100, width: 240, height: 120),
            baseSize: CGSize(width: 240, height: 120)
        )
        let menuTitles = textPin.window.makeContextMenu().items.map(\.title)
        #expect(menuTitles.contains { $0.contains("美化为代码卡片") || $0.contains("Beautify as Code Card") })
        manager.pinWindowDidRequestBeautifyCode(textPin.window)
        #expect(emittedTexts == ["let fromText = 1"])
        #expect(manager.items.contains { $0.id == textPin.id })

        let richPayload = PinRichTextPayload(
            runs: [RichTextRun(text: "let fromRich = 2", isMonospaced: true)],
            plainText: "let fromRich = 2",
            isTruncated: false
        )
        let richPin = manager.addPin(
            content: .richText(richPayload),
            frame: CGRect(x: 120, y: 120, width: 240, height: 120),
            baseSize: CGSize(width: 240, height: 120)
        )
        let richTitles = richPin.window.makeContextMenu().items.map(\.title)
        #expect(richTitles.contains { $0.contains("美化为代码卡片") || $0.contains("Beautify as Code Card") })
        manager.pinWindowDidRequestBeautifyCode(richPin.window)
        #expect(emittedTexts == ["let fromText = 1", "let fromRich = 2"])
        #expect(manager.items.count == 2)
        manager.closeAll()
    }

    @Test("openCodeCard 快捷键、URL 路由与 CLI dry-run 均正常工作")
    func hotkeyURLAndCLIIntegration() throws {
        let suite = "PinSnapTests.CodeCardHotKey.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ShortcutStore(defaults: defaults)
        #expect(store.shortcut(for: .openCodeCard) == nil)
        let combo = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(cmdKey | shiftKey))
        store.setShortcut(combo, for: .openCodeCard)
        #expect(store.shortcut(for: .openCodeCard) == combo)

        let url = try #require(URL(string: "pinsnap://code-card"))
        #expect(try URLCommandRouter.parse(url) == .openCodeCard)

        let scriptURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Scripts/pinsnap-cli.sh")
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["bash", scriptURL.path, "code-card"]
        proc.environment = ["PINSNAP_CLI_DRY_RUN": "1"]
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(proc.terminationStatus == 0)
        #expect(out == "pinsnap://code-card")

        let badURL = try #require(URL(string: "pinsnap://code-card?path=/etc/passwd"))
        #expect(throws: URLCommandError.forbiddenParameter("path")) {
            _ = try URLCommandRouter.parse(badURL)
        }
        let badCLI = Process()
        badCLI.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        badCLI.arguments = ["bash", scriptURL.path, "code-card", "--path", "/tmp/x"]
        badCLI.standardOutput = Pipe()
        badCLI.standardError = Pipe()
        try badCLI.run()
        badCLI.waitUntilExit()
        #expect(badCLI.terminationStatus == 2)
    }

    @Test("M2: Backspace 合并模糊行与 Enter 拆分模糊行时 fail-closed 保留模糊标记")
    func blurSurvivesMergeAndSplit() {
        var marks = CodeLineAnnotations()
        marks.blurredLines = [1]
        let beforeMerge = "// header\nlet secret = \"SK_123\"\nlet b = 2"
        let afterMerge = "// headerlet secret = \"SK_123\"\nlet b = 2"
        marks.adjustForTextEdit(oldText: beforeMerge, newText: afterMerge)
        #expect(marks.blurredLines.contains(0))

        var splitMarks = CodeLineAnnotations()
        splitMarks.blurredLines = [1]
        let beforeSplit = "a\nlet secret = \"SK_123\"\nb"
        let afterSplit = "a\nlet secret = \n\"SK_123\"\nb"
        splitMarks.adjustForTextEdit(oldText: beforeSplit, newText: afterSplit)
        #expect(splitMarks.blurredLines.contains(1))
        #expect(splitMarks.blurredLines.contains(2))
    }

    @MainActor
    @Test("M8/M5/M6/L3: Diff 误报排除、Dotfile 识别、Finder fileURL 剪贴板拦截")
    func diffFalsePositivesDotfilesPasteboardAndPinMenus() throws {
        #expect(!CodeCardDiffDetector.looksLikeGitDiff("-- note 1\n-- note 2\nSELECT 1;"))
        #expect(!CodeCardDiffDetector.looksLikeGitDiff("items:\n- foo\n- bar"))
        #expect(!CodeCardDiffDetector.looksLikeGitDiff("@implementation A\n- (void)a {}\n+ (void)b {}\n@end"))

        #expect(CodeCardFileLoader.isSupportedSourceFile(URL(fileURLWithPath: "/tmp/.gitignore")))
        #expect(CodeCardFileLoader.isSupportedSourceFile(URL(fileURLWithPath: "/tmp/.env")))
        #expect(CodeCardFileLoader
            .loadSourceFile(at: URL(fileURLWithPath: "/tmp/no-such-file-\(UUID().uuidString).swift"))
            == .failure(.unreadable))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapBOM-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let bomURL = tempDir.appendingPathComponent("bom.swift")
        try (Data([0xEF, 0xBB, 0xBF]) + Data("let ok = 1".utf8)).write(to: bomURL)
        if case let .success(loaded) = CodeCardFileLoader.loadSourceFile(at: bomURL) {
            #expect(loaded.code == "let ok = 1")
        } else {
            Issue.record("带 UTF-8 BOM 的 Swift 文件应成功解码并去除 BOM")
        }

        let pbName = NSPasteboard.Name("PinSnapTests.CodeCardPB.\(UUID().uuidString)")
        let testPB = NSPasteboard(name: pbName)
        defer { testPB.releaseGlobally() }
        let service = PasteboardService(pasteboard: testPB)
        let item = NSPasteboardItem()
        item.setString(URL(fileURLWithPath: "/tmp/photo.png").absoluteString, forType: .fileURL)
        item.setString("photo.png", forType: .string)
        testPB.clearContents()
        testPB.writeObjects([item])
        #expect(!service.hasPlainTextOnPasteboard())
        #expect(service.readPlainTextForCodeCard().text == nil)
    }

    @MainActor
    @Test("L3: 非文本贴图（color/image）右键菜单不包含美化为代码卡片入口")
    func nonTextPinsOmitBeautifyMenu() {
        let manager = PinManager()
        manager.ordersWindowsFront = false
        let colorPin = manager.addPin(
            content: .color(hex: "#112233", color: .blue),
            frame: CGRect(x: 0, y: 0, width: 120, height: 80),
            baseSize: CGSize(width: 120, height: 80)
        )
        let titles = colorPin.window.makeContextMenu().items.map(\.title)
        #expect(!titles.contains { $0.contains("美化为代码卡片") || $0.contains("Beautify as Code Card") })
        manager.closeAll()
    }
}
