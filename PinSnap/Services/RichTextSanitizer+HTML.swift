import CoreGraphics
import Foundation

extension RichTextSanitizer {
    private nonisolated static let skippedBlockTags: Set<String> = [
        "script", "style", "iframe", "svg", "object", "embed", "noscript", "head", "title"
    ]

    private nonisolated static let voidSkippedTags: Set<String> = [
        "img", "link", "meta", "input", "base", "source", "track"
    ]

    private nonisolated static let blockBreakTags: Set<String> = [
        "p", "div", "li", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote", "tr"
    ]

    private struct HTMLParseState {
        var style = HTMLStyleState()
        var tagStack: [HTMLTagEntry] = []
        var skippedStack: [String] = []
        var runs: [RichTextRun] = []
        var totalChars = 0
        var isTruncated = false

        mutating func appendText(_ raw: String) {
            guard !raw.isEmpty, !isTruncated else { return }
            let remaining = RichTextSanitizer.maxRenderedCharacters - totalChars
            guard remaining > 0 else {
                isTruncated = true
                return
            }
            let slice = raw.count > remaining ? String(raw.prefix(remaining)) : raw
            if raw.count > remaining { isTruncated = true }
            totalChars += slice.count
            let run = RichTextRun(
                text: slice,
                isBold: style.boldDepth > 0,
                isItalic: style.italicDepth > 0,
                isUnderlined: style.underlineDepth > 0,
                isStrikethrough: style.strikeDepth > 0,
                isMonospaced: style.monoDepth > 0,
                fontSize: style.fontSizeStack.last ?? nil,
                foregroundColor: style.fgColorStack.last ?? nil,
                backgroundColor: style.bgColorStack.last ?? nil
            )
            RichTextSanitizer.appendRun(run, to: &runs)
        }
    }

    private struct HTMLStyleState {
        var boldDepth = 0
        var italicDepth = 0
        var underlineDepth = 0
        var strikeDepth = 0
        var monoDepth = 0
        var fontSizeStack: [CGFloat?] = []
        var fgColorStack: [SRGBColor?] = []
        var bgColorStack: [SRGBColor?] = []

        mutating func adjustFlag(for tag: String, delta: Int) {
            if tag == "b" || tag == "strong" || tag == "h1" || tag == "h2" {
                boldDepth = max(0, boldDepth + delta)
            } else if tag == "i" || tag == "em" {
                italicDepth = max(0, italicDepth + delta)
            } else if tag == "u" {
                underlineDepth = max(0, underlineDepth + delta)
            } else if tag == "s" || tag == "del" {
                strikeDepth = max(0, strikeDepth + delta)
            } else if tag == "code" || tag == "pre" {
                monoDepth = max(0, monoDepth + delta)
            }
        }
    }

    private struct HTMLTagEntry {
        let tagName: String
        let pushedFontSize: Bool
        let pushedFg: Bool
        let pushedBg: Bool
    }

    private struct ParsedTagHeader {
        let name: String
        let attributes: String
        let isClosing: Bool
        let isSelfClosing: Bool
    }

    /// Lightweight allowlist HTML parser (does not use WebView or NSAttributedString HTML import).
    nonisolated static func parseSafeHTML(_ data: Data) -> PinRichTextPayload? {
        guard !data.isEmpty, data.count <= maxInputByteCount,
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
        else { return nil }

        let chars = Array(html)
        var index = 0
        var state = HTMLParseState()

        while index < chars.count, !state.isTruncated {
            if chars[index] == "<" {
                guard let closeIdx = chars[index...].firstIndex(of: ">") else { break }
                let rawTag = String(chars[(index + 1) ..< closeIdx])
                index = closeIdx + 1
                processHTMLTag(rawTag, state: &state)
            } else {
                let start = index
                while index < chars.count, chars[index] != "<" {
                    index += 1
                }
                processHTMLText(String(chars[start ..< index]), state: &state)
            }
        }
        return finalizePayload(runs: state.runs, isTruncated: state.isTruncated)
    }

    private nonisolated static func processHTMLText(_ raw: String, state: inout HTMLParseState) {
        guard state.skippedStack.isEmpty else { return }
        let decoded = decodeHTMLEntities(raw)
        let normalized = state.style.monoDepth > 0
            ? decoded
            : decoded.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        state.appendText(normalized)
    }

    private nonisolated static func processHTMLTag(_ rawTag: String, state: inout HTMLParseState) {
        let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("!") || trimmed.hasPrefix("?") { return }
        guard let parsed = parseTagHeader(trimmed) else { return }

        if updateSkippedStack(for: parsed, state: &state) { return }
        if parsed.isClosing {
            handleClosingTag(parsed.name, state: &state)
        } else if parsed.name == "br" {
            state.appendText("\n")
        } else if !voidSkippedTags.contains(parsed.name) {
            handleOpeningTag(parsed, state: &state)
        }
    }

    /// Returns true when the tag is consumed by skip state; when the active skip stack is empty, also enters the skip
    /// block.
    private nonisolated static func updateSkippedStack(
        for parsed: ParsedTagHeader,
        state: inout HTMLParseState
    ) -> Bool {
        if state.skippedStack.isEmpty {
            guard !parsed.isClosing, skippedBlockTags.contains(parsed.name) else { return false }
            if !parsed.isSelfClosing { state.skippedStack.append(parsed.name) }
            return true
        }
        if parsed.isClosing {
            if state.skippedStack.last == parsed.name { state.skippedStack.removeLast() }
        } else if skippedBlockTags.contains(parsed.name), !parsed.isSelfClosing {
            state.skippedStack.append(parsed.name)
        }
        return true
    }

    private nonisolated static func parseTagHeader(_ raw: String) -> ParsedTagHeader? {
        guard !raw.isEmpty else { return nil }
        var body = raw
        var isClosing = false
        if body.hasPrefix("/") {
            isClosing = true
            body.removeFirst()
        }
        var isSelfClosing = false
        if body.hasSuffix("/") {
            isSelfClosing = true
            body.removeLast()
        }
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        let parts = body.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        return ParsedTagHeader(
            name: String(parts[0]).lowercased(),
            attributes: parts.count > 1 ? String(parts[1]) : "",
            isClosing: isClosing,
            isSelfClosing: isSelfClosing
        )
    }

    private nonisolated static func handleOpeningTag(_ tag: ParsedTagHeader, state: inout HTMLParseState) {
        if tag.name == "li" { state.appendText("\n• ") }
        guard !tag.isSelfClosing else { return }
        state.style.adjustFlag(for: tag.name, delta: 1)

        var pushedSize = false
        if tag.name == "h1" || tag.name == "h2" {
            state.style.fontSizeStack.append(tag.name == "h1" ? 18 : 15)
            pushedSize = true
        }
        let inlineStyle = parseSafeInlineColors(from: tag.attributes)
        if let fg = inlineStyle.foreground { state.style.fgColorStack.append(fg) }
        if let bg = inlineStyle.background { state.style.bgColorStack.append(bg) }
        state.tagStack.append(HTMLTagEntry(
            tagName: tag.name,
            pushedFontSize: pushedSize,
            pushedFg: inlineStyle.foreground != nil,
            pushedBg: inlineStyle.background != nil
        ))
    }

    private nonisolated static func handleClosingTag(_ name: String, state: inout HTMLParseState) {
        guard let idx = state.tagStack.lastIndex(where: { $0.tagName == name }) else { return }
        if blockBreakTags.contains(name) { state.appendText("\n") }
        let removed = Array(state.tagStack[idx...])
        state.tagStack.removeSubrange(idx...)
        for entry in removed.reversed() {
            state.style.adjustFlag(for: entry.tagName, delta: -1)
            if entry.pushedFontSize, !state.style.fontSizeStack.isEmpty {
                state.style.fontSizeStack.removeLast()
            }
            if entry.pushedFg, !state.style.fgColorStack.isEmpty {
                state.style.fgColorStack.removeLast()
            }
            if entry.pushedBg, !state.style.bgColorStack.isEmpty {
                state.style.bgColorStack.removeLast()
            }
        }
    }

    private nonisolated static func parseSafeInlineColors(
        from attributes: String
    ) -> (foreground: SRGBColor?, background: SRGBColor?) {
        let pattern = #"style\s*=\s*["']([^"']{1,512})["']"#
        guard !attributes.isEmpty,
              let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes)),
              let range = Range(match.range(at: 1), in: attributes)
        else { return (nil, nil) }

        var fg: SRGBColor?
        var bg: SRGBColor?
        for declaration in attributes[range].split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let prop = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if prop == "color" {
                fg = parseCSSColor(value)
            } else if prop == "background-color" || prop == "background" {
                bg = parseCSSColor(value)
            }
        }
        return (fg, bg)
    }

    private nonisolated static func parseCSSColor(_ raw: String) -> SRGBColor? {
        if let parsed = ColorConversion.parseHex(raw)?.color { return parsed }
        let named: [String: SRGBColor] = [
            "red": .red, "blue": .blue, "green": .green, "orange": .orange,
            "black": .black, "white": .white, "yellow": .yellow
        ]
        return named[raw.lowercased()]
    }

    private nonisolated static func decodeHTMLEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
