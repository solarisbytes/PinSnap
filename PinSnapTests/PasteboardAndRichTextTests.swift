import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct PasteboardAndRichTextTests {
    private func makeTinyPNGData(width: Int = 12, height: Int = 8) throws -> Data {
        var pixels = [UInt8](repeating: 180, count: width * height * 4)
        let ctx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(ctx.makeImage())
        return try ImageExportEncoder.encode(image, format: .png)
    }

    @Test("When a file:// URL exists without PNG, skip misreading Finder's low-resolution TIFF icon")
    func skipsTIFFIconWhenFileURLPresent() {
        #expect(PasteboardService.shouldSkipTIFFForFileURL(hasPNGData: false, hasFileURL: true))
        #expect(!PasteboardService.shouldSkipTIFFForFileURL(hasPNGData: true, hasFileURL: true))
        #expect(!PasteboardService.shouldSkipTIFFForFileURL(hasPNGData: false, hasFileURL: false))
    }

    @Test("External image files reject symlinks, corrupt files, and oversized pixel metadata")
    func externalImageFileSecurityLimits() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-ext-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pngURL = dir.appendingPathComponent("valid.png")
        try makeTinyPNGData(width: 16, height: 16).write(to: pngURL)
        let ok = await PasteboardService.decodeExternalImageFile(at: pngURL)
        #expect(ok.image != nil)

        let tooLarge = await PasteboardService.decodeExternalImageFile(at: pngURL, maxPixelCount: 100)
        #expect(tooLarge.image == nil)
        #expect(tooLarge.failureMessage?.contains(L10n.tr("pasteboard.error.tooLarge")) == true)

        let symlink = dir.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: pngURL)
        let symlinkResult = await PasteboardService.decodeExternalImageFile(at: symlink)
        #expect(symlinkResult.image == nil)
        #expect(symlinkResult.failureMessage?.contains(L10n.tr("pasteboard.error.symlinkRejected")) == true)

        let corrupt = dir.appendingPathComponent("corrupt.png")
        try Data("not-a-valid-image".utf8).write(to: corrupt)
        let corruptResult = await PasteboardService.decodeExternalImageFile(at: corrupt)
        #expect(corruptResult.image == nil)
    }

    @Test("Allowlist HTML parsing strips script/iframe/img/style completely and keeps only basic styles")
    func htmlSanitizerStripsDangerousTags() throws {
        let html = """
        <div><b>Hello</b> <i style="color:#FF0000">World</i>
        <script>alert('xss')</script>
        <style>body{display:none}</style>
        <img src="https://evil.example/tracker.png" onerror="alert(1)"/>
        <iframe src="https://evil.example">evil</iframe>
        <code>x &lt; y &amp; z</code></div>
        """
        let payload = try #require(RichTextSanitizer.parseSafeHTML(Data(html.utf8)))
        #expect(!payload.plainText.contains("alert"))
        #expect(!payload.plainText.contains("display:none"))
        #expect(!payload.plainText.contains("evil"))
        #expect(payload.plainText.contains("Hello"))
        #expect(payload.plainText.contains("World"))
        #expect(payload.plainText.contains("x < y & z"))
        #expect(payload.hasFormatting)
        #expect(payload.runs.contains { $0.isBold && $0.text.contains("Hello") })
        #expect(payload.runs.contains { $0.isItalic && $0.foregroundColor?.hexString == "#FF0000" })
        #expect(payload.runs.contains { $0.isMonospaced && $0.text.contains("x < y & z") })
    }

    @Test("Oversized HTML input is safely truncated and marked isTruncated")
    func htmlSanitizerTruncatesOversizedOutput() throws {
        let longText = String(repeating: "A", count: RichTextSanitizer.maxRenderedCharacters + 500)
        let html = "<p><b>\(longText)</b></p>"
        let payload = try #require(RichTextSanitizer.parseSafeHTML(Data(html.utf8)))
        #expect(payload.isTruncated)
        #expect(payload.plainText.count == RichTextSanitizer.maxRenderedCharacters)
    }

    @Test("Pasteboard read isolation: HTML rich text returns .richText and color HEX takes priority over rich text")
    func pasteboardRichTextAndColorPriority() async {
        let name = NSPasteboard.Name("io.github.solarisbytes.PinSnap.r7.\(UUID().uuidString)")
        let board = NSPasteboard(name: name)
        defer { board.releaseGlobally() }
        let service = PasteboardService(pasteboard: board)

        board.clearContents()
        board.setString("Bold Text", forType: .string)
        board.setData(Data("<b>Bold Text</b>".utf8), forType: .html)
        if case let .richText(payload) = await service.readPinPayload() {
            #expect(payload.plainText == "Bold Text")
        } else {
            Issue.record("Expected parsing as .richText")
        }

        board.clearContents()
        board.setString("#112233", forType: .string)
        board.setData(Data("<b>#112233</b>".utf8), forType: .html)
        if case let .color(hex, _) = await service.readPinPayload() {
            #expect(hex == "#112233")
        } else {
            Issue.record("Color HEX should take priority over rich text")
        }
    }

    @Test("Nested script tag content does not leak and malformed closing tags do not pollute later style stacks")
    func malformedHTMLStackAndNestedSkippedTags() throws {
        let html = "<div>Safe<script><script>alert(1)</script>evil()</script>After</div>"
        let payload = try #require(RichTextSanitizer.parseSafeHTML(Data(html.utf8)))
        #expect(!payload.plainText.contains("alert"))
        #expect(!payload.plainText.contains("evil"))
        #expect(payload.plainText.contains("Safe"))
        #expect(payload.plainText.contains("After"))

        let brokenNesting = "<b><i>one</b>two</i>"
        let nestedPayload = try #require(RichTextSanitizer.parseSafeHTML(Data(brokenNesting.utf8)))
        let twoRun = try #require(nestedPayload.runs.first { $0.text.contains("two") })
        #expect(!twoRun.isBold)
        #expect(!twoRun.isItalic)
    }

    @Test("External image decoding rejects non-allowlisted formats such as BMP regardless of extension spoofing")
    func externalImageRejectsNonAllowlistedUTI() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-uti-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let bmpData = try #require(try NSBitmapImageRep(cgImage: makeTinyImage()).representation(
            using: .bmp,
            properties: [:]
        ))
        let disguised = dir.appendingPathComponent("fake.png")
        try bmpData.write(to: disguised)
        let result = await PasteboardService.decodeExternalImageFile(at: disguised)
        #expect(result.image == nil)
        #expect(result.failureMessage != nil)
    }

    private func makeTinyImage() throws -> CGImage {
        let context = try #require(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 32,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }
}
