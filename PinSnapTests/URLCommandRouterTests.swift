import Foundation
@testable import PinSnap
import Testing

struct URLCommandRouterTests {
    @Test("Parses all valid pinsnap:// commands and allowlisted parameters")
    func parseValidCommands() throws {
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://capture"))) == .capture)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://capture-ocr"))) == .captureOCR)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://pin"))) == .pinClipboard)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://pins/toggle"))) == .togglePinsVisibility)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://pins/show"))) == .showAllPins)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://pins/hide"))) == .hideAllPins)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://pins/close-all"))) == .closeAllPins)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://pins/reopen"))) == .reopenLastClosedPin)
        #expect(try URLCommandRouter
            .parse(#require(URL(string: "pinsnap://pins/restore-mouse"))) == .restoreAllMouseEvents)
        #expect(try URLCommandRouter.parse(#require(URL(string: "pinsnap://delay"))) == .delayedCapture(seconds: nil))
        #expect(try URLCommandRouter
            .parse(#require(URL(string: "pinsnap://delay?seconds=5"))) == .delayedCapture(seconds: 5))
        #expect(
            try URLCommandRouter.parse(#require(URL(string: "pinsnap://whiteboard?color=1f2937&width=800&height=600")))
                == .openWhiteboard(colorHex: "#1F2937", width: 800, height: 600)
        )
    }

    @Test(
        "Rejects invalid schemes, long URLs, unauthorized write paths, traversal, and out-of-range values"
    )
    func rejectUnsafeOrInvalidURLs() throws {
        let invalidCases: [(String, URLCommandError)] = [
            ("https://example.com/capture", .invalidScheme),
            ("pinsnap://user:pass@capture", .forbiddenURLComponent),
            ("pinsnap://capture:8080", .forbiddenURLComponent),
            ("pinsnap://capture#frag", .forbiddenURLComponent),
            ("pinsnap://pins/../capture", .forbiddenURLComponent),
            ("pinsnap://capture?output=/tmp/a.png", .forbiddenParameter("output")),
            ("pinsnap://whiteboard?path=/etc/passwd", .forbiddenParameter("path")),
            ("pinsnap://whiteboard?exec=whoami", .forbiddenParameter("exec")),
            ("pinsnap://delay?seconds=99", .invalidParameterValue("seconds")),
            ("pinsnap://whiteboard?color=red", .invalidParameterValue("color")),
            ("pinsnap://whiteboard?width=50", .invalidParameterValue("width")),
            ("pinsnap://delay?seconds=5&seconds=8", .duplicateParameter("seconds")),
            ("pinsnap://whiteboard?width=800&width=900", .duplicateParameter("width")),
            ("pinsnap://unknown", .unknownCommand)
        ]
        for (raw, expected) in invalidCases {
            let url = try #require(URL(string: raw))
            #expect(throws: expected) {
                _ = try URLCommandRouter.parse(url)
            }
        }
        let oversized = try #require(URL(string: "pinsnap://capture?\(String(repeating: "a", count: 600))"))
        #expect(throws: URLCommandError.urlTooLong) {
            _ = try URLCommandRouter.parse(oversized)
        }
    }

    @Test("Scripts/pinsnap-cli.sh supports dry-run and argument validation and rejects unauthorized options")
    func cliScriptDryRunAndSecurityRejection() throws {
        let scriptURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Scripts/pinsnap-cli.sh")

        let helpProc = Process()
        helpProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        helpProc.arguments = ["bash", scriptURL.path, "--help"]
        helpProc.standardOutput = Pipe()
        helpProc.standardError = Pipe()
        try helpProc.run()
        helpProc.waitUntilExit()
        #expect(helpProc.terminationStatus == 0)

        let dryProc = Process()
        let pipe = Pipe()
        dryProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        dryProc.arguments = [
            "bash",
            scriptURL.path,
            "whiteboard",
            "--color",
            "#1F2937",
            "--width",
            "800",
            "--height",
            "500"
        ]
        dryProc.environment = ["PINSNAP_CLI_DRY_RUN": "1"]
        dryProc.standardOutput = pipe
        dryProc.standardError = Pipe()
        try dryProc.run()
        dryProc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(dryProc.terminationStatus == 0)
        #expect(out == "pinsnap://whiteboard?color=1F2937&width=800&height=500")

        let badProc = Process()
        badProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        badProc.arguments = ["bash", scriptURL.path, "whiteboard", "--output", "/tmp/x.png"]
        badProc.standardOutput = Pipe()
        badProc.standardError = Pipe()
        try badProc.run()
        badProc.waitUntilExit()
        #expect(badProc.terminationStatus == 2)
    }
}
