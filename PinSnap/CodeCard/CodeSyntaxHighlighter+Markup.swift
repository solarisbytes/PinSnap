import Foundation

extension CodeSyntaxHighlighter {
    static func scanJSONLine(_ line: String) -> [CodeHighlightToken] {
        let units = Array(line.utf16)
        var index = 0
        var tokens: [CodeHighlightToken] = []
        while index < units.count {
            let unit = units[index]
            if unit == 0x22 {
                let end = consumeQuotedString(units, from: index, quote: 0x22, tokens: &tokens)
                if isFollowedByChar(units, from: end, target: 0x3A), !tokens.isEmpty {
                    let last = tokens.removeLast()
                    tokens.append(CodeHighlightToken(range: last.range, kind: .function))
                }
                index = end
            } else if isDigit(unit) || (unit == 0x2D && index + 1 < units.count && isDigit(units[index + 1])) {
                index = consumeNumber(
                    units,
                    from: index + (unit == 0x2D ? 1 : 0),
                    tokenStart: index,
                    tokens: &tokens
                )
            } else if isIdentifierStart(unit) {
                let end = scanWordEnd(units, from: index)
                let word = String(decoding: units[index ..< end], as: UTF16.self)
                if word == "true" || word == "false" || word == "null" {
                    appendToken(&tokens, start: index, end: end, kind: .keyword)
                }
                index = end
            } else {
                index += 1
            }
        }
        return tokens
    }

    static func scanHTMLLine(_ line: String, state: inout LexerState) -> [CodeHighlightToken] {
        let units = Array(line.utf16)
        var index = 0
        var tokens: [CodeHighlightToken] = []
        while index < units.count {
            if state.inHTMLComment {
                let start = index
                while index < units.count, !matches("-->", in: units, at: index) { index += 1 }
                if index < units.count {
                    index += 3
                    state.inHTMLComment = false
                }
                appendToken(&tokens, start: start, end: index, kind: .comment)
            } else if matches("<!--", in: units, at: index) {
                state.inHTMLComment = true
                let start = index
                index += 4
                while index < units.count, !matches("-->", in: units, at: index) { index += 1 }
                if index < units.count {
                    index += 3
                    state.inHTMLComment = false
                }
                appendToken(&tokens, start: start, end: index, kind: .comment)
            } else if state.inHTMLTag {
                index = consumeHTMLTagBody(units, from: index, state: &state, tokens: &tokens)
            } else if units[index] == 0x3C {
                index = consumeHTMLTag(units, from: index, state: &state, tokens: &tokens)
            } else {
                index += 1
            }
        }
        return tokens
    }

    private static func consumeHTMLTag(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        state: inout LexerState,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        var cursor = index + 1
        if cursor < units.count, units[cursor] == 0x2F || units[cursor] == 0x21 { cursor += 1 }
        let nameEnd = scanTagNameEnd(units, from: cursor)
        appendToken(&tokens, start: index, end: nameEnd, kind: .keyword)
        state.inHTMLTag = true
        return consumeHTMLTagBody(units, from: nameEnd, state: &state, tokens: &tokens)
    }

    private static func consumeHTMLTagBody(
        _ units: [UTF16.CodeUnit],
        from start: Int,
        state: inout LexerState,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        var cursor = start
        while cursor < units.count {
            let unit = units[cursor]
            if unit == 0x3E {
                appendToken(&tokens, start: cursor, end: cursor + 1, kind: .keyword)
                state.inHTMLTag = false
                return cursor + 1
            }
            if unit == 0x22 || unit == 0x27 {
                cursor = consumeQuotedString(units, from: cursor, quote: unit, tokens: &tokens)
            } else if isIdentifierStart(unit) {
                let attrEnd = scanTagNameEnd(units, from: cursor)
                appendToken(&tokens, start: cursor, end: attrEnd, kind: .function)
                cursor = attrEnd
            } else {
                cursor += 1
            }
        }
        return cursor
    }

    static func scanCSSLine(_ line: String, state: inout LexerState) -> [CodeHighlightToken] {
        let units = Array(line.utf16)
        let block = BlockCommentDelimiter(open: "/*", close: "*/", nestable: false)
        var index = 0
        var tokens: [CodeHighlightToken] = []
        while index < units.count {
            if state.blockCommentDepth > 0 {
                index = consumeBlockComment(units, from: index, delimiter: block, state: &state, tokens: &tokens)
            } else if matches("/*", in: units, at: index) {
                state.blockCommentDepth = 1
                index = consumeBlockComment(
                    units, from: index + 2, tokenStart: index, delimiter: block, state: &state, tokens: &tokens
                )
            } else if units[index] == 0x22 || units[index] == 0x27 {
                index = consumeQuotedString(units, from: index, quote: units[index], tokens: &tokens)
            } else if units[index] == 0x23 {
                let end = scanWordEnd(units, from: index + 1)
                appendToken(&tokens, start: index, end: end, kind: .number)
                index = max(end, index + 1)
            } else if isDigit(units[index]) {
                index = consumeNumber(units, from: index, tokens: &tokens)
            } else if isIdentifierStart(units[index]) || units[index] == 0x2E || units[index] == 0x2D {
                let nameStart = units[index] == 0x2E ? index + 1 : index
                let end = scanTagNameEnd(units, from: nameStart)
                let kind: CodeTokenKind = isFollowedByChar(units, from: end, target: 0x3A) ? .function : .type
                appendToken(&tokens, start: index, end: end, kind: kind)
                index = max(end, index + 1)
            } else {
                index += 1
            }
        }
        return tokens
    }
}

extension CodeSyntaxHighlighter {
    static func appendToken(_ tokens: inout [CodeHighlightToken], start: Int, end: Int, kind: CodeTokenKind) {
        guard end > start else { return }
        tokens.append(CodeHighlightToken(range: NSRange(location: start, length: end - start), kind: kind))
    }

    static func matches(_ pattern: String, in units: [UTF16.CodeUnit], at index: Int) -> Bool {
        let patUnits = Array(pattern.utf16)
        guard index + patUnits.count <= units.count else { return false }
        for offset in patUnits.indices where units[index + offset] != patUnits[offset] {
            return false
        }
        return true
    }

    static func isWhitespace(_ unit: UTF16.CodeUnit) -> Bool {
        unit == 0x20 || unit == 0x09
    }

    static func isDigit(_ unit: UTF16.CodeUnit) -> Bool {
        unit >= 0x30 && unit <= 0x39
    }

    static func isHexDigit(_ unit: UTF16.CodeUnit) -> Bool {
        isDigit(unit) || (unit >= 0x41 && unit <= 0x46) || (unit >= 0x61 && unit <= 0x66)
    }

    static func isIdentifierStart(_ unit: UTF16.CodeUnit) -> Bool {
        (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) || unit == 0x5F || unit == 0x24
    }

    static func isIdentifierPart(_ unit: UTF16.CodeUnit) -> Bool {
        isIdentifierStart(unit) || isDigit(unit)
    }

    static func scanWordEnd(_ units: [UTF16.CodeUnit], from start: Int) -> Int {
        var cursor = start
        while cursor < units.count, isIdentifierPart(units[cursor]) { cursor += 1 }
        return cursor
    }

    static func scanTagNameEnd(_ units: [UTF16.CodeUnit], from start: Int) -> Int {
        var cursor = start
        while cursor < units.count, isIdentifierPart(units[cursor]) || units[cursor] == 0x2D { cursor += 1 }
        return cursor
    }

    static func isOperatorChar(_ unit: UTF16.CodeUnit) -> Bool {
        let ops: Set<UTF16.CodeUnit> = [0x2B, 0x2D, 0x2A, 0x2F, 0x3D, 0x21, 0x3C, 0x3E, 0x26, 0x7C, 0x3F, 0x25, 0x5E]
        return ops.contains(unit)
    }

    static func isFollowedByOpenParen(_ units: [UTF16.CodeUnit], from index: Int) -> Bool {
        isFollowedByChar(units, from: index, target: 0x28)
    }

    static func isFollowedByChar(_ units: [UTF16.CodeUnit], from index: Int, target: UTF16.CodeUnit) -> Bool {
        var cursor = index
        while cursor < units.count, isWhitespace(units[cursor]) { cursor += 1 }
        return cursor < units.count && units[cursor] == target
    }
}
