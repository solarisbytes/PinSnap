import Foundation

struct CodeHighlightToken: Equatable, Sendable {
    let range: NSRange
    let kind: CodeTokenKind
}

struct LexerState {
    var blockCommentDepth = 0
    var multiLineStringDelimiter: String?
    var inHTMLComment = false
    var inHTMLTag = false
    var multiLineAllowsEscapes = true
}

enum CodeSyntaxHighlighter {
    static func resolveLanguage(explicit: CodeLanguage, title: String, code: String) -> CodeLanguage {
        if explicit != .auto {
            return explicit
        }
        if let fromName = CodeLanguage.fromFileName(title), fromName != .auto {
            return fromName
        }
        return CodeSyntaxLanguageDetector.detectLanguageByHeuristics(code: code)
    }

    static func highlight(lines: [String], language: CodeLanguage) -> [[CodeHighlightToken]] {
        guard language != .plainText, language != .auto else {
            return lines.map { _ in [] }
        }
        var state = LexerState()
        switch language {
        case .json:
            return lines.map { scanJSONLine($0) }
        case .html:
            return lines.map { scanHTMLLine($0, state: &state) }
        case .css:
            return lines.map { scanCSSLine($0, state: &state) }
        default:
            let rules = LanguageLexRules.rules(for: language)
            return lines.map { scanCodeLine($0, rules: rules, state: &state) }
        }
    }

    private static func scanCodeLine(
        _ line: String,
        rules: LanguageLexRules,
        state: inout LexerState
    ) -> [CodeHighlightToken] {
        let units = Array(line.utf16)
        let length = units.count
        var index = 0
        var tokens: [CodeHighlightToken] = []

        while index < length {
            if state.blockCommentDepth > 0, let block = rules.blockComment {
                index = consumeBlockComment(units, from: index, delimiter: block, state: &state, tokens: &tokens)
                continue
            }
            if let delimiter = state.multiLineStringDelimiter {
                index = consumeMultiLineString(units, from: index, delimiter: delimiter, state: &state, tokens: &tokens)
                continue
            }
            if isWhitespace(units[index]) {
                index += 1
                continue
            }
            if let next = tryConsumeCommentOrString(units, from: index, rules: rules, state: &state, tokens: &tokens) {
                index = next
                continue
            }
            index = consumeCodeAtom(units, from: index, rules: rules, tokens: &tokens)
        }
        return tokens
    }

    private static func tryConsumeCommentOrString(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        rules: LanguageLexRules,
        state: inout LexerState,
        tokens: inout [CodeHighlightToken]
    ) -> Int? {
        for prefix in rules.lineCommentPrefixes where matches(prefix, in: units, at: index) {
            appendToken(&tokens, start: index, end: units.count, kind: .comment)
            return units.count
        }
        if let block = rules.blockComment, matches(block.open, in: units, at: index) {
            state.blockCommentDepth = 1
            return consumeBlockComment(
                units,
                from: index + block.open.utf16.count,
                tokenStart: index,
                delimiter: block,
                state: &state,
                tokens: &tokens
            )
        }
        if rules.supportsTripleQuotes, matches("\"\"\"", in: units, at: index) {
            state.multiLineStringDelimiter = "\"\"\""
            state.multiLineAllowsEscapes = true
            return consumeMultiLineString(
                units,
                from: index + 3,
                tokenStart: index,
                delimiter: "\"\"\"",
                state: &state,
                tokens: &tokens
            )
        }
        if rules.supportsBacktickStrings, units[index] == 0x60 {
            state.multiLineStringDelimiter = "`"
            state.multiLineAllowsEscapes = rules.allowsBacktickEscapes
            return consumeMultiLineString(
                units,
                from: index + 1,
                tokenStart: index,
                delimiter: "`",
                state: &state,
                tokens: &tokens
            )
        }
        if units[index] == 0x22 || (rules.supportsSingleQuotes && units[index] == 0x27) {
            let allowsEscapes = units[index] == 0x27 ? rules.allowsSingleQuoteEscapes : true
            return consumeQuotedString(
                units,
                from: index,
                quote: units[index],
                allowsEscapes: allowsEscapes,
                tokens: &tokens
            )
        }
        return nil
    }

    private static func consumeCodeAtom(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        rules: LanguageLexRules,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        let codeUnit = units[index]
        if rules.supportsHashDirectives, codeUnit == 0x23 {
            let end = scanWordEnd(units, from: index + 1)
            appendToken(&tokens, start: index, end: end, kind: .preprocessor)
            return max(end, index + 1)
        }
        if rules.supportsAtAttributes, codeUnit == 0x40 {
            let end = scanWordEnd(units, from: index + 1)
            if end > index + 1 {
                appendToken(&tokens, start: index, end: end, kind: .preprocessor)
                return end
            }
        }
        if isDigit(codeUnit) {
            return consumeNumber(units, from: index, tokens: &tokens)
        }
        if isIdentifierStart(codeUnit) {
            return consumeIdentifier(units, from: index, rules: rules, tokens: &tokens)
        }
        if isOperatorChar(codeUnit) {
            appendToken(&tokens, start: index, end: index + 1, kind: .operator)
        }
        return index + 1
    }

    static func consumeBlockComment(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        tokenStart: Int? = nil,
        delimiter: BlockCommentDelimiter,
        state: inout LexerState,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        let start = tokenStart ?? index
        var cursor = index
        let openLen = delimiter.open.utf16.count
        let closeLen = delimiter.close.utf16.count
        while cursor < units.count {
            if delimiter.nestable, matches(delimiter.open, in: units, at: cursor) {
                state.blockCommentDepth += 1
                cursor += openLen
            } else if matches(delimiter.close, in: units, at: cursor) {
                state.blockCommentDepth -= 1
                cursor += closeLen
                if state.blockCommentDepth <= 0 {
                    state.blockCommentDepth = 0
                    appendToken(&tokens, start: start, end: cursor, kind: .comment)
                    return cursor
                }
            } else {
                cursor += 1
            }
        }
        appendToken(&tokens, start: start, end: units.count, kind: .comment)
        return units.count
    }

    private static func consumeMultiLineString(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        tokenStart: Int? = nil,
        delimiter: String,
        state: inout LexerState,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        let start = tokenStart ?? index
        var cursor = index
        let delimLen = delimiter.utf16.count
        while cursor < units.count {
            if state.multiLineAllowsEscapes, units[cursor] == 0x5C {
                cursor = min(cursor + 2, units.count)
            } else if matches(delimiter, in: units, at: cursor) {
                cursor += delimLen
                state.multiLineStringDelimiter = nil
                appendToken(&tokens, start: start, end: cursor, kind: .string)
                return cursor
            } else {
                cursor += 1
            }
        }
        appendToken(&tokens, start: start, end: units.count, kind: .string)
        return units.count
    }

    static func consumeQuotedString(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        quote: UTF16.CodeUnit,
        allowsEscapes: Bool = true,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        var cursor = index + 1
        while cursor < units.count {
            let unit = units[cursor]
            if allowsEscapes, unit == 0x5C {
                cursor = min(cursor + 2, units.count)
            } else if unit == quote {
                cursor += 1
                break
            } else {
                cursor += 1
            }
        }
        appendToken(&tokens, start: index, end: cursor, kind: .string)
        return cursor
    }

    static func consumeNumber(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        tokenStart: Int? = nil,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        let start = tokenStart ?? index
        var cursor = index
        var isHex = false
        if units[cursor] == 0x30, cursor + 1 < units.count {
            let next = units[cursor + 1]
            if next == 0x78 || next == 0x58 {
                isHex = true
                cursor += 2
            } else if next == 0x62 || next == 0x42 || next == 0x6F || next == 0x4F {
                cursor += 2
            }
        }
        while cursor < units.count {
            let unit = units[cursor]
            let valid = isHex ? (isHexDigit(unit) || unit == 0x5F) : (isDigit(unit) || unit == 0x5F || unit == 0x2E)
            if valid { cursor += 1 } else { break }
        }
        if !isHex, cursor + 1 < units.count, units[cursor] == 0x65 || units[cursor] == 0x45 {
            var expCursor = cursor + 1
            if expCursor < units.count, units[expCursor] == 0x2B || units[expCursor] == 0x2D { expCursor += 1 }
            if expCursor < units.count, isDigit(units[expCursor]) {
                cursor = expCursor
                while cursor < units.count, isDigit(units[cursor]) { cursor += 1 }
            }
        }
        appendToken(&tokens, start: start, end: cursor, kind: .number)
        return cursor
    }

    private static func consumeIdentifier(
        _ units: [UTF16.CodeUnit],
        from index: Int,
        rules: LanguageLexRules,
        tokens: inout [CodeHighlightToken]
    ) -> Int {
        let end = scanWordEnd(units, from: index)
        let word = String(decoding: units[index ..< end], as: UTF16.self)
        let lookup = rules.caseInsensitiveKeywords ? word.uppercased() : word

        if rules.keywords.contains(lookup) {
            appendToken(&tokens, start: index, end: end, kind: .keyword)
        } else if rules.builtinTypes.contains(lookup) {
            appendToken(&tokens, start: index, end: end, kind: .type)
        } else if let first = word.first, first.isUppercase, word.count > 1 || first.isLetter {
            appendToken(&tokens, start: index, end: end, kind: .type)
        } else if isFollowedByOpenParen(units, from: end) {
            appendToken(&tokens, start: index, end: end, kind: .function)
        }
        return end
    }
}
