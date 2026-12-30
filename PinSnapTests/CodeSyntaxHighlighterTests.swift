import Foundation
@testable import PinSnap
import Testing

private struct LanguageTokenCase {
    let language: CodeLanguage
    let lines: [String]
    let expectedKind: CodeTokenKind
    let expectedText: String
}

struct CodeSyntaxHighlighterTests {
    @Test("Language detection follows the three-level priority: file extension > heuristic score > plain text fallback")
    func threeTierLanguageResolution() {
        #expect(CodeSyntaxHighlighter.resolveLanguage(
            explicit: .python,
            title: "main.swift",
            code: "func hello() {}"
        ) == .python)
        #expect(CodeSyntaxHighlighter.resolveLanguage(
            explicit: .auto,
            title: "main.swift",
            code: "def foo():\n    return 1"
        ) == .swift)
        #expect(CodeSyntaxHighlighter.resolveLanguage(
            explicit: .auto,
            title: "script.py",
            code: "const value = 42;"
        ) == .python)
        #expect(CodeSyntaxHighlighter.resolveLanguage(
            explicit: .auto,
            title: "",
            code: "import AppKit\n@MainActor\nfunc run() {\n    guard let val = opt else { return }\n}"
        ) == .swift)
        #expect(CodeSyntaxHighlighter.resolveLanguage(
            explicit: .auto,
            title: "",
            code: "{\"name\": \"PinSnap\", \"count\": 2}"
        ) == .json)
        #expect(CodeSyntaxHighlighter.resolveLanguage(
            explicit: .auto,
            title: "",
            code: "#!/usr/bin/env bash\nset -euo pipefail\necho hi"
        ) == .bash)
        #expect(CodeSyntaxHighlighter.resolveLanguage(
            explicit: .auto,
            title: "",
            code: "hello world"
        ) == .plainText)
    }

    @Test(
        "Swift highlighting covers keywords, attributes, types, functions, escapes, numbers, nested block comments"
    )
    func swiftTokenizationAndNestedComments() {
        let lines = [
            "/* outer /* inner */",
            "still comment */",
            "@MainActor func greet(name: String = \"a\\\"b\") -> Int {",
            "    return 0xFF // tail comment",
            "}"
        ]
        let tokens = CodeSyntaxHighlighter.highlight(lines: lines, language: .swift)
        assertValidTokens(tokens, for: lines)

        #expect(tokens[0].contains { $0.kind == .comment })
        #expect(tokens[1].contains { $0.kind == .comment })
        #expect(tokenText(tokens[2], line: lines[2], kind: .preprocessor).contains("@MainActor"))
        #expect(tokenText(tokens[2], line: lines[2], kind: .keyword).contains("func"))
        #expect(tokenText(tokens[2], line: lines[2], kind: .function).contains("greet"))
        #expect(tokenText(tokens[2], line: lines[2], kind: .type).contains("String"))
        #expect(tokenText(tokens[2], line: lines[2], kind: .string).contains("\"a\\\"b\""))
        #expect(tokenText(tokens[3], line: lines[3], kind: .number).contains("0xFF"))
        #expect(tokenText(tokens[3], line: lines[3], kind: .comment).contains("// tail comment"))
    }

    @Test("Covers Python, JS/TS, Go, Rust, Bash, JSON, HTML, CSS, SQL, C/Java, and plain text")
    func multiLanguageTokenCoverage() {
        for testCase in Self.multiLanguageCases {
            let result = CodeSyntaxHighlighter.highlight(lines: testCase.lines, language: testCase.language)
            assertValidTokens(result, for: testCase.lines)
            let matched = zip(result, testCase.lines).flatMap { lineTokens, lineText in
                tokenText(lineTokens, line: lineText, kind: testCase.expectedKind)
            }
            #expect(
                matched.contains(testCase.expectedText),
                "Language token kind mismatch for \(testCase.expectedText)"
            )
        }
        let plainLines = ["func hello() { /* not comment */ }"]
        #expect(CodeSyntaxHighlighter.highlight(lines: plainLines, language: .plainText) == [[]])
    }

    private static let multiLanguageCases: [LanguageTokenCase] = [
        .init(
            language: .python,
            lines: ["\"\"\"doc", "line\"\"\"", "def calc(num): return 12"],
            expectedKind: .string,
            expectedText: "line\"\"\""
        ),
        .init(
            language: .javascript,
            lines: ["const fn = `tpl", "end`;"],
            expectedKind: .string,
            expectedText: "end`"
        ),
        .init(
            language: .typescript,
            lines: ["interface User { name: string }"],
            expectedKind: .keyword,
            expectedText: "interface"
        ),
        .init(
            language: .go,
            lines: ["package main", "func main() { fmt.Println(1) }"],
            expectedKind: .keyword,
            expectedText: "package"
        ),
        .init(
            language: .rust,
            lines: ["pub fn run() -> Result<i32, String> { Ok(1) }"],
            expectedKind: .type,
            expectedText: "Result"
        ),
        .init(language: .bash, lines: ["export FOO='bar' # note"], expectedKind: .comment, expectedText: "# note"),
        .init(
            language: .json,
            lines: ["{\"key\": true, \"num\": 42}"],
            expectedKind: .function,
            expectedText: "\"key\""
        ),
        .init(
            language: .html,
            lines: ["<!-- c", "end --><div class=\"box\">hi</div>"],
            expectedKind: .function,
            expectedText: "class"
        ),
        .init(
            language: .css,
            lines: [".card { color: #FFF; padding: 12px; }"],
            expectedKind: .function,
            expectedText: "color"
        ),
        .init(
            language: .sql,
            lines: ["select id from users where active = true"],
            expectedKind: .keyword,
            expectedText: "select"
        ),
        .init(
            language: .cFamily,
            lines: ["#include <stdio.h>", "int main() { return 0; }"],
            expectedKind: .preprocessor,
            expectedText: "#include"
        )
    ]

    @Test("Multi-language heuristic detection covers SQL, CSS, C++, Go, Rust, TypeScript, and HTML")
    func heuristicDetectionCoverage() {
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "SELECT id FROM orders WHERE total > 100 ORDER BY id;"
        ) == .sql)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: ".btn { display: flex; padding: 8px; color: #333; }"
        ) == .css)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "#include <iostream>\nint main() { std::cout << 1; }"
        ) == .cFamily)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "package main\nfunc (s *Srv) Run() { fmt.Println(\"ok\") }"
        ) == .go)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "pub fn main() {\n    let mut val = 1;\n    println!(\"{}\", val);\n}"
        ) == .rust)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: """
            const MAX_SCOPES_PER_POOL: usize = 32;
            const DETAIL_SUMMARY: &str = "provider reported rate limit";

            #[derive(Debug, Clone, PartialEq, Eq)]
            pub(crate) struct RunQuotaSnapshot {
                pub pool_key: String,
                pub model: Option<String>,
            }

            impl AvailabilityPolicy {
                pub(crate) fn from_static(config: &StaticConfig) -> Self {
                    Self { ttl: config.availability_ttl_secs }
                }
            }
            """
        ) == .rust)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "struct Point { x: i32, y: i32 }\nlet origin = Point { x: 0, y: 0 };"
        ) == .rust)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "HashMap<String, Integer> cache = new HashMap<>();"
        ) != .rust)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "interface Item { id: number; name: string; }"
        ) == .typescript)
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(
            code: "<!DOCTYPE html><html><body><div>hi</div></body></html>"
        ) == .html)
    }

    @Test(
        "M7: CSS dots/units, JSON negatives, Go/Bash raw strings, JSX/TS/CRLF heuristics, HTML multiline tags"
    )
    func lexerAndDetectorEdgeCases() {
        let cssLines = [".card { width: 90deg; margin: 2em; height: 1e-5; }"]
        let cssTokens = CodeSyntaxHighlighter.highlight(lines: cssLines, language: .css)
        assertValidTokens(cssTokens, for: cssLines)
        #expect(tokenText(cssTokens[0], line: cssLines[0], kind: .type).contains(".card"))
        #expect(tokenText(cssTokens[0], line: cssLines[0], kind: .number).contains("90"))
        #expect(!tokenText(cssTokens[0], line: cssLines[0], kind: .number).contains("90de"))
        #expect(tokenText(cssTokens[0], line: cssLines[0], kind: .number).contains("1e-5"))

        let jsonLines = ["{\"neg\": -42}"]
        let jsonTokens = CodeSyntaxHighlighter.highlight(lines: jsonLines, language: .json)
        #expect(tokenText(jsonTokens[0], line: jsonLines[0], kind: .number).contains("-42"))

        let goLines = ["s := `C:\\path\\`", "fmt.Println(s)"]
        let goTokens = CodeSyntaxHighlighter.highlight(lines: goLines, language: .go)
        #expect(!goTokens[1].allSatisfy { $0.kind == .string })

        let bashLines = ["echo 'foo\\' && echo ok"]
        let bashTokens = CodeSyntaxHighlighter.highlight(lines: bashLines, language: .bash)
        #expect(tokenText(bashTokens[0], line: bashLines[0], kind: .keyword).contains("echo"))

        let htmlLines = ["<div", "  class=\"box\">hi</div>"]
        let htmlTokens = CodeSyntaxHighlighter.highlight(lines: htmlLines, language: .html)
        #expect(tokenText(htmlTokens[1], line: htmlLines[1], kind: .function).contains("class"))

        let tsx = "interface Props { name: string }\nexport function App({ name }: Props) { return <div>{name}</div> }"
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(code: tsx) == .typescript)
        let tsJS = "const greet = (name: string) => { console.log(name); };"
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(code: tsJS) == .typescript)
        let pyCRLF = "def greet():\r\n    return 1\r\n"
        #expect(CodeSyntaxLanguageDetector.detectLanguageByHeuristics(code: pyCRLF) == .python)
    }

    private func assertValidTokens(_ tokenLines: [[CodeHighlightToken]], for lines: [String]) {
        #expect(tokenLines.count == lines.count)
        for (lineTokens, lineText) in zip(tokenLines, lines) {
            let maxLen = (lineText as NSString).length
            var previousEnd = 0
            for token in lineTokens {
                #expect(token.range.location >= previousEnd)
                #expect(token.range.length > 0)
                #expect(NSMaxRange(token.range) <= maxLen)
                previousEnd = NSMaxRange(token.range)
            }
        }
    }

    private func tokenText(_ tokens: [CodeHighlightToken], line: String, kind: CodeTokenKind) -> [String] {
        let nsLine = line as NSString
        return tokens.filter { $0.kind == kind }.map { nsLine.substring(with: $0.range) }
    }
}
