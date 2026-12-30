import CoreGraphics
import Foundation

enum CodeLanguage: String, CaseIterable, Identifiable, Equatable, Sendable {
    case auto
    case swift
    case python
    case javascript
    case typescript
    case go
    case rust
    case bash
    case json
    case html
    case css
    case sql
    case cFamily
    case plainText

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: L10n.tr("codeCard.lang.auto")
        case .swift: "Swift"
        case .python: "Python"
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .go: "Go"
        case .rust: "Rust"
        case .bash: "Bash / Shell"
        case .json: "JSON"
        case .html: "HTML"
        case .css: "CSS"
        case .sql: "SQL"
        case .cFamily: "C / C++ / Java"
        case .plainText: L10n.tr("codeCard.lang.plainText")
        }
    }

    private static let extensionLanguageMap: [String: CodeLanguage] = [
        "swift": .swift, "py": .python,
        "js": .javascript, "mjs": .javascript, "cjs": .javascript, "jsx": .javascript,
        "ts": .typescript, "mts": .typescript, "cts": .typescript, "tsx": .typescript,
        "go": .go, "rs": .rust,
        "sh": .bash, "bash": .bash, "zsh": .bash,
        "json": .json, "jsonc": .json,
        "html": .html, "htm": .html, "xml": .html, "svg": .html,
        "css": .css, "scss": .css, "less": .css,
        "sql": .sql,
        "c": .cFamily, "h": .cFamily, "cc": .cFamily, "cpp": .cFamily, "cxx": .cFamily,
        "hpp": .cFamily, "m": .cFamily, "mm": .cFamily, "java": .cFamily,
        "txt": .plainText, "md": .plainText, "markdown": .plainText
    ]

    static func fromFileName(_ name: String) -> CodeLanguage? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return extensionLanguageMap[(trimmed as NSString).pathExtension.lowercased()]
    }
}

enum CodeCardWidthMode: String, CaseIterable, Equatable, Sendable {
    case auto, compact, medium, wide

    var fixedCardWidth: CGFloat? {
        switch self {
        case .auto: nil
        case .compact: 520
        case .medium: 680
        case .wide: 880
        }
    }

    var displayTitle: String {
        switch self {
        case .auto: L10n.tr("codeCard.width.auto")
        case .compact: L10n.tr("codeCard.width.compact")
        case .medium: L10n.tr("codeCard.width.medium")
        case .wide: L10n.tr("codeCard.width.wide")
        }
    }
}

enum CodeCardExportScale: Int, CaseIterable, Equatable, Sendable {
    case twoX = 2, threeX = 3

    var displayTitle: String { "\(rawValue)x" }
    var cgFloatValue: CGFloat { CGFloat(rawValue) }
}

enum CodeDiffLineKind: Equatable, Sendable {
    case added
    case removed
}

struct CodeLineAnnotations: Equatable, Sendable {
    var highlightedLines: Set<Int> = []
    var blurredLines: Set<Int> = []
    var diffAddedLines: Set<Int> = []
    var diffRemovedLines: Set<Int> = []
    var dimUnfocusedLines = false
    var hideDiffMarkers = false

    var hasAnyFocusOrDiffMarks: Bool {
        !highlightedLines.isEmpty || !blurredLines.isEmpty || !diffAddedLines.isEmpty || !diffRemovedLines.isEmpty
    }

    var hasAnyDiffLines: Bool {
        !diffAddedLines.isEmpty || !diffRemovedLines.isEmpty
    }

    var shouldDimOtherLines: Bool { dimUnfocusedLines && hasAnyFocusOrDiffMarks }

    func isFocused(line index: Int) -> Bool {
        highlightedLines.contains(index) || blurredLines.contains(index) || diffKind(forLine: index) != nil
    }

    func hasAnyMark(in lines: Set<Int>) -> Bool {
        !lines.isDisjoint(with: highlightedLines)
            || !lines.isDisjoint(with: blurredLines)
            || !lines.isDisjoint(with: diffAddedLines)
            || !lines.isDisjoint(with: diffRemovedLines)
    }

    func diffKind(forLine index: Int) -> CodeDiffLineKind? {
        if diffAddedLines.contains(index) { return .added }
        if diffRemovedLines.contains(index) { return .removed }
        return nil
    }

    mutating func toggleHighlight(lines: Set<Int>) {
        guard !lines.isEmpty else { return }
        if lines.isSubset(of: highlightedLines) {
            highlightedLines.subtract(lines)
        } else {
            highlightedLines.formUnion(lines)
        }
    }

    mutating func toggleBlur(lines: Set<Int>) {
        guard !lines.isEmpty else { return }
        if lines.isSubset(of: blurredLines) {
            blurredLines.subtract(lines)
        } else {
            blurredLines.formUnion(lines)
        }
    }

    mutating func toggleDiff(_ kind: CodeDiffLineKind, lines: Set<Int>) {
        guard !lines.isEmpty else { return }
        switch kind {
        case .added:
            if lines.isSubset(of: diffAddedLines) {
                diffAddedLines.subtract(lines)
            } else {
                diffRemovedLines.subtract(lines)
                diffAddedLines.formUnion(lines)
            }
        case .removed:
            if lines.isSubset(of: diffRemovedLines) {
                diffRemovedLines.subtract(lines)
            } else {
                diffAddedLines.subtract(lines)
                diffRemovedLines.formUnion(lines)
            }
        }
    }

    mutating func clear(lines: Set<Int>) {
        highlightedLines.subtract(lines)
        blurredLines.subtract(lines)
        diffAddedLines.subtract(lines)
        diffRemovedLines.subtract(lines)
        if !hasAnyDiffLines { hideDiffMarkers = false }
    }

    mutating func clearAll() {
        highlightedLines.removeAll()
        blurredLines.removeAll()
        diffAddedLines.removeAll()
        diffRemovedLines.removeAll()
        dimUnfocusedLines = false
        hideDiffMarkers = false
    }

    mutating func adjustForTextEdit(oldText: String, newText: String) {
        guard oldText != newText else { return }
        if newText.isEmpty {
            highlightedLines.removeAll()
            blurredLines.removeAll()
            diffAddedLines.removeAll()
            diffRemovedLines.removeAll()
            hideDiffMarkers = false
            return
        }
        let oldLines = CodeCardDocument.splitLines(oldText)
        let newLines = CodeCardDocument.splitLines(newText)
        let prefixCount = Self.commonPrefixCount(oldLines, newLines)
        let suffixCount = Self.commonSuffixCount(oldLines, newLines, prefixCount: prefixCount)
        let oldSuffixStart = oldLines.count - suffixCount
        let newChangedCount = newLines.count - prefixCount - suffixCount
        let delta = newLines.count - oldLines.count

        highlightedLines = remapSet(
            highlightedLines,
            prefix: prefixCount,
            oldSuffix: oldSuffixStart,
            newMid: newChangedCount,
            delta: delta
        )
        blurredLines = remapBlurred(
            blurredLines,
            prefix: prefixCount,
            oldSuffix: oldSuffixStart,
            newMid: newChangedCount,
            delta: delta
        )
        diffAddedLines = remapSet(
            diffAddedLines,
            prefix: prefixCount,
            oldSuffix: oldSuffixStart,
            newMid: newChangedCount,
            delta: delta
        )
        diffRemovedLines = remapSet(
            diffRemovedLines,
            prefix: prefixCount,
            oldSuffix: oldSuffixStart,
            newMid: newChangedCount,
            delta: delta
        )
        if !hasAnyDiffLines { hideDiffMarkers = false }
    }

    private func remapSet(_ indices: Set<Int>, prefix: Int, oldSuffix: Int, newMid: Int, delta: Int) -> Set<Int> {
        Self.remap(indices, prefixCount: prefix, oldSuffixStart: oldSuffix, newChangedCount: newMid, delta: delta)
    }

    private func remapBlurred(_ indices: Set<Int>, prefix: Int, oldSuffix: Int, newMid: Int, delta: Int) -> Set<Int> {
        var remapped: Set<Int> = []
        var changedHadBlur = false
        for index in indices {
            if index < prefix {
                remapped.insert(index)
            } else if index >= oldSuffix {
                let shifted = index + delta
                if shifted >= 0 { remapped.insert(shifted) }
            } else {
                changedHadBlur = true
            }
        }
        if changedHadBlur, newMid > 0 {
            for offset in 0 ..< newMid { remapped.insert(prefix + offset) }
        }
        return remapped
    }

    private static func commonPrefixCount(_ lhs: [String], _ rhs: [String]) -> Int {
        let limit = min(lhs.count, rhs.count)
        var index = 0
        while index < limit, lhs[index] == rhs[index] {
            index += 1
        }
        return index
    }

    private static func commonSuffixCount(_ lhs: [String], _ rhs: [String], prefixCount: Int) -> Int {
        let maxSuffix = min(lhs.count - prefixCount, rhs.count - prefixCount)
        var count = 0
        while count < maxSuffix, lhs[lhs.count - 1 - count] == rhs[rhs.count - 1 - count] {
            count += 1
        }
        return count
    }

    private static func remap(
        _ indices: Set<Int>,
        prefixCount: Int,
        oldSuffixStart: Int,
        newChangedCount: Int,
        delta: Int
    ) -> Set<Int> {
        var remapped: Set<Int> = []
        for index in indices {
            if index < prefixCount {
                remapped.insert(index)
            } else if index >= oldSuffixStart {
                let shifted = index + delta
                if shifted >= 0 {
                    remapped.insert(shifted)
                }
            } else if newChangedCount > 0, (index - prefixCount) < newChangedCount {
                remapped.insert(index)
            }
        }
        return remapped
    }
}

struct CodeCardStyle: Equatable, Sendable {
    static let defaultFontName = "SFMono-Regular"
    static let paddingPresets: [CGFloat] = [0, 16, 32, 48, 64, 80]
    static let cornerRadiusPresets: [CGFloat] = [0, 8, 12, 16, 24]
    static let minPadding: CGFloat = 0, maxPadding: CGFloat = 80
    static let minCornerRadius: CGFloat = 0, maxCornerRadius: CGFloat = 32
    static let defaultCornerRadius: CGFloat = 12
    static let minCustomCardWidth: CGFloat = 320, maxCustomCardWidth: CGFloat = 1200
    static let minFontSize: CGFloat = 11, maxFontSize: CGFloat = 24
    static let defaultFontSize: CGFloat = 14, defaultPadding: CGFloat = 48

    var themeID: CodeCardThemeID = .xcodeDark
    var backgroundStyle: CodeCardBackgroundStyle = .gradient(.hyper)
    var windowChromeStyle: CodeCardWindowChromeStyle = .followTheme
    var showTrafficLights = true
    var padding: CGFloat = CodeCardStyle.defaultPadding
    var cornerRadius: CGFloat = CodeCardStyle.defaultCornerRadius
    var fontSize: CGFloat = CodeCardStyle.defaultFontSize
    var fontName: String = CodeCardStyle.defaultFontName
    var showLineNumbers = true
    var widthMode: CodeCardWidthMode = .auto
    var customCardWidth: CGFloat?
    var tabWidth = 4
    var exportScale: CodeCardExportScale = .twoX
    var lastManualLanguage: CodeLanguage = .auto
    static let `default` = CodeCardStyle()

    var theme: CodeCardTheme {
        CodeCardTheme.theme(for: themeID)
    }

    static func clampedCornerRadius(_ raw: CGFloat) -> CGFloat {
        raw.isFinite ? min(max(raw, minCornerRadius), maxCornerRadius) : defaultCornerRadius
    }

    static func clampedCustomCardWidth(_ raw: CGFloat) -> CGFloat {
        raw.isFinite ? min(max(raw.rounded(), minCustomCardWidth), maxCustomCardWidth) : minCustomCardWidth
    }

    static func sanitizedCustomCardWidth(_ raw: CGFloat?) -> CGFloat? {
        guard let raw, raw.isFinite, raw > 0 else { return nil }
        return clampedCustomCardWidth(raw)
    }

    static func normalized(
        themeID: CodeCardThemeID = .xcodeDark,
        backgroundStyle: CodeCardBackgroundStyle = .gradient(.hyper),
        windowChromeStyle: CodeCardWindowChromeStyle = .followTheme, showTrafficLights: Bool = true,
        padding: CGFloat = defaultPadding, cornerRadius: CGFloat = defaultCornerRadius,
        fontSize: CGFloat = defaultFontSize, fontName: String = defaultFontName,
        showLineNumbers: Bool = true, widthMode: CodeCardWidthMode = .auto,
        customCardWidth: CGFloat? = nil, tabWidth: Int = 4,
        exportScale: CodeCardExportScale = .twoX, lastManualLanguage: CodeLanguage = .auto
    ) -> CodeCardStyle {
        let clampedPadding = padding.isFinite ? min(max(padding, minPadding), maxPadding) : defaultPadding
        let trimmedFont = fontName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBackground: CodeCardBackgroundStyle = switch backgroundStyle {
        case let .solid(hex): .solid(hex: ColorConversion.parseHex(hex)?.hex ?? CodeCardBackgroundStyle.defaultSolidHex)
        case .gradient, .transparent: backgroundStyle
        }
        return CodeCardStyle(
            themeID: themeID, backgroundStyle: resolvedBackground, windowChromeStyle: windowChromeStyle,
            showTrafficLights: showTrafficLights, padding: clampedPadding,
            cornerRadius: Self.clampedCornerRadius(cornerRadius),
            fontSize: fontSize.isFinite ? min(max(fontSize, minFontSize), maxFontSize) : defaultFontSize,
            fontName: trimmedFont.isEmpty ? defaultFontName : trimmedFont, showLineNumbers: showLineNumbers,
            widthMode: widthMode, customCardWidth: Self.sanitizedCustomCardWidth(customCardWidth),
            tabWidth: tabWidth <= 2 ? 2 : 4, exportScale: exportScale, lastManualLanguage: lastManualLanguage
        )
    }
}

struct CodeCardDocument: Equatable, Sendable {
    var code: String
    var title: String
    var language: CodeLanguage
    var style: CodeCardStyle
    var annotations: CodeLineAnnotations

    init(
        code: String = "", title: String = "", language: CodeLanguage = .auto,
        style: CodeCardStyle = .default, annotations: CodeLineAnnotations = CodeLineAnnotations()
    ) {
        self.code = code
        self.title = title
        self.language = language
        self.style = style
        self.annotations = annotations
    }

    var resolvedLanguage: CodeLanguage {
        CodeSyntaxHighlighter.resolveLanguage(explicit: language, title: title, code: code)
    }

    static func splitLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }
}
