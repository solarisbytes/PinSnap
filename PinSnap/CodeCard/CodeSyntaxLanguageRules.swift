import Foundation

struct BlockCommentDelimiter: Sendable {
    let open: String
    let close: String
    let nestable: Bool
}

struct LanguageLexRules: Sendable {
    let keywords: Set<String>
    let builtinTypes: Set<String>
    let lineCommentPrefixes: [String]
    let blockComment: BlockCommentDelimiter?
    let supportsSingleQuotes: Bool
    let supportsBacktickStrings: Bool
    let supportsTripleQuotes: Bool
    let supportsHashDirectives: Bool
    let supportsAtAttributes: Bool
    let caseInsensitiveKeywords: Bool
    var allowsSingleQuoteEscapes: Bool = true
    var allowsBacktickEscapes: Bool = true

    static func rules(for language: CodeLanguage) -> LanguageLexRules {
        switch language {
        case .swift: swiftRules
        case .python: pythonRules
        case .javascript: javascriptRules
        case .typescript: typescriptRules
        case .go: goRules
        case .rust: rustRules
        case .bash: bashRules
        case .sql: sqlRules
        case .cFamily: cFamilyRules
        case .auto, .json, .html, .css, .plainText: emptyRules
        }
    }

    private static let emptyRules = LanguageLexRules(
        keywords: [],
        builtinTypes: [],
        lineCommentPrefixes: [],
        blockComment: nil,
        supportsSingleQuotes: false,
        supportsBacktickStrings: false,
        supportsTripleQuotes: false,
        supportsHashDirectives: false,
        supportsAtAttributes: false,
        caseInsensitiveKeywords: false
    )

    private static let swiftRules = LanguageLexRules(
        keywords: [
            "actor", "as", "async", "await", "break", "case", "catch", "class", "continue",
            "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough",
            "false", "fileprivate", "for", "func", "guard", "if", "import", "in", "init",
            "inout", "internal", "is", "let", "mutating", "nil", "nonisolated", "open",
            "operator", "private", "protocol", "public", "repeat", "rethrows", "return",
            "self", "Self", "some", "any", "static", "struct", "subscript", "super", "switch",
            "throw", "throws", "true", "try", "typealias", "var", "where", "while", "weak",
            "unowned", "final", "override", "required", "convenience", "lazy"
        ],
        builtinTypes: [
            "Any", "AnyObject", "Array", "Bool", "CGFloat", "CGImage", "CGPoint", "CGRect",
            "CGSize", "Character", "Data", "Date", "Dictionary", "Double", "Error", "Float",
            "Int", "Int8", "Int16", "Int32", "Int64", "Never", "Optional", "Result",
            "Sendable", "Set", "String", "Task", "UInt", "UInt8", "UInt16", "UInt32", "UInt64",
            "URL", "UUID", "Void"
        ],
        lineCommentPrefixes: ["//"],
        blockComment: BlockCommentDelimiter(open: "/*", close: "*/", nestable: true),
        supportsSingleQuotes: false,
        supportsBacktickStrings: false,
        supportsTripleQuotes: true,
        supportsHashDirectives: true,
        supportsAtAttributes: true,
        caseInsensitiveKeywords: false
    )

    private static let pythonRules = LanguageLexRules(
        keywords: [
            "and", "as", "assert", "async", "await", "break", "class", "continue", "def",
            "del", "elif", "else", "except", "False", "finally", "for", "from", "global",
            "if", "import", "in", "is", "lambda", "match", "case", "None", "nonlocal", "not",
            "or", "pass", "raise", "return", "self", "True", "try", "while", "with", "yield"
        ],
        builtinTypes: [
            "bool", "bytes", "dict", "float", "frozenset", "int", "list", "object",
            "set", "str", "tuple", "type", "Any", "Dict", "List", "Optional", "Tuple"
        ],
        lineCommentPrefixes: ["#"],
        blockComment: nil,
        supportsSingleQuotes: true,
        supportsBacktickStrings: false,
        supportsTripleQuotes: true,
        supportsHashDirectives: false,
        supportsAtAttributes: true,
        caseInsensitiveKeywords: false
    )

    private static let javascriptRules = LanguageLexRules(
        keywords: [
            "async", "await", "break", "case", "catch", "class", "const", "continue",
            "debugger", "default", "delete", "do", "else", "export", "extends", "false",
            "finally", "for", "from", "function", "get", "if", "import", "in", "instanceof",
            "let", "new", "null", "of", "return", "set", "static", "super", "switch", "this",
            "throw", "true", "try", "typeof", "undefined", "var", "void", "while", "yield"
        ],
        builtinTypes: [
            "Array", "BigInt", "Boolean", "Date", "Error", "Function", "JSON", "Map",
            "Math", "Number", "Object", "Promise", "RegExp", "Set", "String", "Symbol",
            "console", "document", "window"
        ],
        lineCommentPrefixes: ["//"],
        blockComment: BlockCommentDelimiter(open: "/*", close: "*/", nestable: false),
        supportsSingleQuotes: true,
        supportsBacktickStrings: true,
        supportsTripleQuotes: false,
        supportsHashDirectives: false,
        supportsAtAttributes: true,
        caseInsensitiveKeywords: false
    )

    private static let typescriptRules = LanguageLexRules(
        keywords: javascriptRules.keywords.union([
            "abstract", "as", "declare", "enum", "implements", "infer", "interface", "is",
            "keyof", "namespace", "never", "override", "private", "protected", "public",
            "readonly", "satisfies", "type", "unknown"
        ]),
        builtinTypes: javascriptRules.builtinTypes.union([
            "any", "boolean", "bigint", "number", "object", "string", "symbol",
            "Partial", "Pick", "Omit", "Record", "Readonly", "Required"
        ]),
        lineCommentPrefixes: ["//"],
        blockComment: BlockCommentDelimiter(open: "/*", close: "*/", nestable: false),
        supportsSingleQuotes: true,
        supportsBacktickStrings: true,
        supportsTripleQuotes: false,
        supportsHashDirectives: false,
        supportsAtAttributes: true,
        caseInsensitiveKeywords: false
    )

    private static let goRules = LanguageLexRules(
        keywords: [
            "break", "case", "chan", "const", "continue", "default", "defer", "else",
            "fallthrough", "false", "for", "func", "go", "goto", "if", "import", "interface",
            "map", "nil", "package", "range", "return", "select", "struct", "switch", "true",
            "type", "var"
        ],
        builtinTypes: [
            "any", "bool", "byte", "comparable", "error", "float32", "float64", "int",
            "int8", "int16", "int32", "int64", "rune", "string", "uint", "uint8", "uint16",
            "uint32", "uint64", "uintptr"
        ],
        lineCommentPrefixes: ["//"],
        blockComment: BlockCommentDelimiter(open: "/*", close: "*/", nestable: false),
        supportsSingleQuotes: true,
        supportsBacktickStrings: true,
        supportsTripleQuotes: false,
        supportsHashDirectives: false,
        supportsAtAttributes: false,
        caseInsensitiveKeywords: false,
        allowsBacktickEscapes: false
    )

    private static let rustRules = LanguageLexRules(
        keywords: [
            "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else",
            "enum", "extern", "false", "fn", "for", "if", "impl", "in", "let", "loop",
            "match", "mod", "move", "mut", "pub", "ref", "return", "self", "Self", "static",
            "struct", "super", "trait", "true", "type", "unsafe", "use", "where", "while"
        ],
        builtinTypes: [
            "bool", "char", "f32", "f64", "i8", "i16", "i32", "i64", "i128", "isize",
            "str", "u8", "u16", "u32", "u64", "u128", "usize", "Option", "Result", "String",
            "Vec", "Box", "Rc", "Arc", "Some", "None", "Ok", "Err"
        ],
        lineCommentPrefixes: ["//"],
        blockComment: BlockCommentDelimiter(open: "/*", close: "*/", nestable: true),
        supportsSingleQuotes: false,
        supportsBacktickStrings: false,
        supportsTripleQuotes: false,
        supportsHashDirectives: true,
        supportsAtAttributes: false,
        caseInsensitiveKeywords: false
    )

    private static let bashRules = LanguageLexRules(
        keywords: [
            "case", "do", "done", "elif", "else", "esac", "export", "fi", "for", "function",
            "if", "in", "local", "readonly", "return", "select", "set", "shift", "source",
            "then", "unset", "until", "while", "echo", "exit", "true", "false"
        ],
        builtinTypes: [
            "cd", "chmod", "cp", "curl", "env", "find", "git", "grep", "ls", "mkdir",
            "mv", "printf", "rm", "sed", "awk", "sudo", "test"
        ],
        lineCommentPrefixes: ["#"],
        blockComment: nil,
        supportsSingleQuotes: true,
        supportsBacktickStrings: true,
        supportsTripleQuotes: false,
        supportsHashDirectives: false,
        supportsAtAttributes: false,
        caseInsensitiveKeywords: false,
        allowsSingleQuoteEscapes: false
    )

    private static let sqlRules = LanguageLexRules(
        keywords: [
            "ADD", "ALL", "ALTER", "AND", "AS", "ASC", "BETWEEN", "BY", "CASE", "CREATE",
            "DELETE", "DESC", "DISTINCT", "DROP", "ELSE", "END", "EXISTS", "FALSE", "FROM",
            "FULL", "GROUP", "HAVING", "IN", "INDEX", "INNER", "INSERT", "INTO", "IS",
            "JOIN", "KEY", "LEFT", "LIKE", "LIMIT", "NOT", "NULL", "OFFSET", "ON", "OR",
            "ORDER", "OUTER", "PRIMARY", "RIGHT", "SELECT", "SET", "TABLE", "THEN", "TRUE",
            "UNION", "UNIQUE", "UPDATE", "VALUES", "WHEN", "WHERE", "WITH"
        ],
        builtinTypes: [
            "BIGINT", "BLOB", "BOOLEAN", "CHAR", "DATE", "DATETIME", "DECIMAL", "FLOAT",
            "INT", "INTEGER", "JSON", "NUMERIC", "REAL", "SERIAL", "SMALLINT", "TEXT",
            "TIMESTAMP", "UUID", "VARCHAR"
        ],
        lineCommentPrefixes: ["--"],
        blockComment: BlockCommentDelimiter(open: "/*", close: "*/", nestable: false),
        supportsSingleQuotes: true,
        supportsBacktickStrings: true,
        supportsTripleQuotes: false,
        supportsHashDirectives: false,
        supportsAtAttributes: false,
        caseInsensitiveKeywords: true
    )

    private static let cFamilyRules = LanguageLexRules(
        keywords: [
            "auto", "bool", "break", "case", "catch", "class", "const", "constexpr",
            "continue", "default", "delete", "do", "else", "enum", "explicit", "extends",
            "extern", "false", "final", "for", "goto", "if", "implements", "import",
            "inline", "interface", "namespace", "new", "noexcept", "null", "nullptr",
            "operator", "override", "package", "private", "protected", "public", "return",
            "sizeof", "static", "struct", "super", "switch", "template", "this", "throw",
            "throws", "true", "try", "typedef", "typename", "using", "virtual", "void",
            "volatile", "while"
        ],
        builtinTypes: [
            "boolean", "byte", "char", "double", "float", "int", "int8_t", "int16_t",
            "int32_t", "int64_t", "long", "short", "size_t", "std", "string", "String",
            "uint8_t", "uint16_t", "uint32_t", "uint64_t", "unsigned", "vector"
        ],
        lineCommentPrefixes: ["//"],
        blockComment: BlockCommentDelimiter(open: "/*", close: "*/", nestable: false),
        supportsSingleQuotes: true,
        supportsBacktickStrings: false,
        supportsTripleQuotes: false,
        supportsHashDirectives: true,
        supportsAtAttributes: true,
        caseInsensitiveKeywords: false
    )
}

enum CodeSyntaxLanguageDetector {
    static func detectLanguageByHeuristics(code: String) -> CodeLanguage {
        let normalized = code
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plainText }
        if let shebang = detectShebang(trimmed) { return shebang }
        if looksLikeJSON(trimmed) { return .json }
        if isStandaloneHTML(trimmed) { return .html }

        var scores: [CodeLanguage: Int] = [:]
        scoreSwift(trimmed, into: &scores)
        scorePython(trimmed, into: &scores)
        scoreGoAndRust(trimmed, into: &scores)
        scoreJSTS(trimmed, into: &scores)
        scoreShellSQLCSSC(trimmed, into: &scores)
        if looksLikeHTMLFragment(trimmed) {
            scores[.html, default: 0] += 3
        }
        if scores[.typescript, default: 0] >= 2 {
            scores[.typescript, default: 0] += scores[.javascript, default: 0]
        }

        guard let best = scores.max(by: { lhs, rhs in
            lhs.value == rhs.value ? lhs.key.rawValue > rhs.key.rawValue : lhs.value < rhs.value
        }), best.value >= 2 else {
            return .plainText
        }
        return best.key
    }

    private static func detectShebang(_ code: String) -> CodeLanguage? {
        guard code.hasPrefix("#!") else { return nil }
        let firstLine = code.prefix { $0 != "\n" }.lowercased()
        if firstLine.contains("python") { return .python }
        if firstLine.contains("bash") || firstLine.contains("/sh") || firstLine.contains("zsh") { return .bash }
        if firstLine.contains("node") { return .javascript }
        return nil
    }

    private static func looksLikeJSON(_ text: String) -> Bool {
        guard (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]")),
              let data = text.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    private static func isStandaloneHTML(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") { return true }
        let codeSignals = ["import ", "export ", "func ", "function ", "const ", "interface ", "def ", "return "]
        return lower.hasPrefix("<") && lower.hasSuffix(">")
            && looksLikeHTMLFragment(text)
            && !codeSignals.contains { lower.contains($0) }
    }

    private static func looksLikeHTMLFragment(_ text: String) -> Bool {
        let lower = text.lowercased()
        return (lower.contains("<div") && lower.contains("</div>"))
            || (lower.contains("<span") && lower.contains("</span>"))
            || (lower.contains("<script") && lower.contains("</script>"))
    }

    private static func scoreSwift(_ text: String, into scores: inout [CodeLanguage: Int]) {
        addScore(text, lang: .swift, patterns: [
            ("guard let ", 3), ("if let ", 2), ("@MainActor", 3), ("@Observable", 3),
            ("import SwiftUI", 4), ("import AppKit", 4), ("import Foundation", 3),
            ("func ", 1), (" -> ", 1), ("struct ", 1), ("enum ", 1), ("var ", 1), ("let ", 1)
        ], into: &scores)
    }

    private static func scorePython(_ text: String, into scores: inout [CodeLanguage: Int]) {
        addScore(text, lang: .python, patterns: [
            ("def ", 2), ("elif ", 3), ("__init__", 3), ("__name__", 3),
            ("from ", 1), ("pri" + "nt(", 1), ("self.", 2), ("True", 1), ("False", 1), ("None", 1)
        ], into: &scores)
        if text.contains("def "), text.contains(":\n") {
            scores[.python, default: 0] += 2
        }
    }

    private static func scoreGoAndRust(_ text: String, into scores: inout [CodeLanguage: Int]) {
        addScore(text, lang: .go, patterns: [
            ("package ", 2), ("func (", 3), (":= ", 2), ("fmt.", 3), ("defer ", 2), ("go func", 3)
        ], into: &scores)
        addScore(text, lang: .rust, patterns: [
            ("fn ", 2), ("let mut ", 3), ("pub fn ", 3), ("impl ", 2), ("println!", 3),
            ("match ", 1), ("Option<", 2), ("Result<", 2), ("&str", 2),
            ("#[derive", 4), ("pub(crate) ", 3), ("pub struct ", 3), ("pub enum ", 3),
            ("pub trait ", 3), ("-> Self", 3), (": usize", 3), (": isize", 3),
            (": u32", 3), (": u64", 3), (": i32", 3), (": i64", 3), ("&mut ", 2),
            ("Vec<", 2), ("unwrap()", 2)
        ], into: &scores)
    }

    private static func scoreJSTS(_ text: String, into scores: inout [CodeLanguage: Int]) {
        addScore(text, lang: .typescript, patterns: [
            ("interface ", 3), (": string", 3), (": number", 3), (": boolean", 3),
            ("export type ", 3), ("as const", 2), ("readonly ", 2)
        ], into: &scores)
        addScore(text, lang: .javascript, patterns: [
            ("const ", 2), (" => ", 2), ("console.log", 3), ("function ", 2),
            ("export default ", 2), ("module.exports", 3), ("document.", 2)
        ], into: &scores)
    }

    private static func scoreShellSQLCSSC(_ text: String, into scores: inout [CodeLanguage: Int]) {
        let upper = text.uppercased()
        addScore(upper, lang: .sql, patterns: [
            ("SELECT ", 2), (" FROM ", 2), (" WHERE ", 2), ("CREATE TABLE", 4),
            ("INSERT INTO", 4), ("GROUP BY", 3), ("ORDER BY", 3), ("JOIN ", 2)
        ], into: &scores)
        addScore(text, lang: .bash, patterns: [
            ("set -euo", 4), ("echo ", 2), ("export ", 2), ("fi\n", 2), ("done\n", 2), ("#!/", 3)
        ], into: &scores)
        addScore(text, lang: .css, patterns: [
            ("display:", 2), ("color:", 2), ("margin:", 2), ("padding:", 2), ("background:", 2), ("px;", 2)
        ], into: &scores)
        addScore(text, lang: .cFamily, patterns: [
            ("#include <", 4), ("#include \"", 4), ("std::", 3), ("int main(", 3),
            ("public class ", 3), ("System.out", 3), ("nullptr", 3)
        ], into: &scores)
    }

    private static func addScore(
        _ text: String,
        lang: CodeLanguage,
        patterns: [(String, Int)],
        into scores: inout [CodeLanguage: Int]
    ) {
        for (pattern, weight) in patterns where text.contains(pattern) {
            scores[lang, default: 0] += weight
        }
    }
}
