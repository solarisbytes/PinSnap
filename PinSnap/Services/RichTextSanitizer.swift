import AppKit
import Foundation

struct RichTextRun: Equatable, Sendable {
    var text: String
    var isBold: Bool = false
    var isItalic: Bool = false
    var isUnderlined: Bool = false
    var isStrikethrough: Bool = false
    var isMonospaced: Bool = false
    var fontSize: CGFloat?
    var foregroundColor: SRGBColor?
    var backgroundColor: SRGBColor?

    var hasFormatting: Bool {
        isBold || isItalic || isUnderlined || isStrikethrough || isMonospaced
            || foregroundColor != nil || backgroundColor != nil
    }
}

struct PinRichTextPayload: Equatable, Sendable {
    let runs: [RichTextRun]
    let plainText: String
    let isTruncated: Bool

    var hasFormatting: Bool {
        runs.contains(where: \.hasFormatting)
    }
}

/// Purely local, zero-network, zero-script rich text allowlist parser and sanitizer.
enum RichTextSanitizer {
    nonisolated static let maxInputByteCount = 64 * 1024
    nonisolated static let maxRenderedCharacters = 12000

    /// Local RTF allowlist extraction: keeps only safe text and basic typography styles, dropping attachments and links
    /// entirely.
    nonisolated static func parseSafeRTF(_ data: Data) -> PinRichTextPayload? {
        guard !data.isEmpty, data.count <= maxInputByteCount,
              let attributed = try? NSAttributedString(
                  data: data,
                  options: [.documentType: NSAttributedString.DocumentType.rtf],
                  documentAttributes: nil
              )
        else { return nil }

        let fullRange = NSRange(location: 0, length: attributed.length)
        var runs: [RichTextRun] = []
        var totalChars = 0
        var isTruncated = false

        attributed.enumerateAttributes(in: fullRange, options: []) { attrs, range, stop in
            guard attrs[.attachment] == nil else { return }
            let raw = (attributed.string as NSString).substring(with: range)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
            guard !raw.isEmpty else { return }

            let remaining = maxRenderedCharacters - totalChars
            guard remaining > 0 else {
                isTruncated = true
                stop.pointee = true
                return
            }
            let slice = raw.count > remaining ? String(raw.prefix(remaining)) : raw
            if raw.count > remaining { isTruncated = true }
            totalChars += slice.count

            let run = makeRTFRun(text: slice, attributes: attrs)
            appendRun(run, to: &runs)
            if isTruncated { stop.pointee = true }
        }
        return finalizePayload(runs: runs, isTruncated: isTruncated)
    }

    private nonisolated static func makeRTFRun(
        text: String,
        attributes attrs: [NSAttributedString.Key: Any]
    ) -> RichTextRun {
        let font = attrs[.font] as? NSFont
        let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
        let isMono = font.map { $0.fontDescriptor.symbolicTraits.contains(.monoSpace) } ?? false
        return RichTextRun(
            text: text,
            isBold: traits.contains(.boldFontMask),
            isItalic: traits.contains(.italicFontMask),
            isUnderlined: (attrs[.underlineStyle] as? Int ?? 0) != 0,
            isStrikethrough: (attrs[.strikethroughStyle] as? Int ?? 0) != 0,
            isMonospaced: isMono,
            fontSize: font.map { min(max($0.pointSize, 10), 28) },
            foregroundColor: (attrs[.foregroundColor] as? NSColor).flatMap(toSRGB),
            backgroundColor: (attrs[.backgroundColor] as? NSColor).flatMap(toSRGB)
        )
    }

    nonisolated static func makeAttributedString(from payload: PinRichTextPayload) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let baseDarkText = NSColor(white: 0.12, alpha: 1.0)
        for run in payload.runs {
            let size = min(max(run.fontSize ?? 13, 10), 28)
            var font: NSFont = run.isMonospaced
                ? .monospacedSystemFont(ofSize: size, weight: run.isBold ? .semibold : .regular)
                : .systemFont(ofSize: size, weight: run.isBold ? .bold : .regular)
            if run.isItalic {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: sanitizedForegroundColor(run.foregroundColor, fallback: baseDarkText)
            ]
            if let bg = run.backgroundColor {
                attrs[.backgroundColor] = bg.nsColor
            }
            if run.isUnderlined {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            if run.isStrikethrough {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            output.append(NSAttributedString(string: run.text, attributes: attrs))
        }
        return output
    }

    nonisolated static func appendRun(_ run: RichTextRun, to runs: inout [RichTextRun]) {
        if let last = runs.last, canMerge(last, with: run) {
            runs[runs.count - 1].text += run.text
        } else {
            runs.append(run)
        }
    }

    nonisolated static func canMerge(_ lhs: RichTextRun, with rhs: RichTextRun) -> Bool {
        lhs.isBold == rhs.isBold
            && lhs.isItalic == rhs.isItalic
            && lhs.isUnderlined == rhs.isUnderlined
            && lhs.isStrikethrough == rhs.isStrikethrough
            && lhs.isMonospaced == rhs.isMonospaced
            && lhs.fontSize == rhs.fontSize
            && lhs.foregroundColor == rhs.foregroundColor
            && lhs.backgroundColor == rhs.backgroundColor
    }

    nonisolated static func finalizePayload(
        runs: [RichTextRun],
        isTruncated: Bool
    ) -> PinRichTextPayload? {
        let plain = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return nil }
        return PinRichTextPayload(runs: runs, plainText: plain, isTruncated: isTruncated)
    }

    private nonisolated static func toSRGB(_ color: NSColor) -> SRGBColor? {
        guard let converted = color.usingColorSpace(.sRGB) else { return nil }
        return SRGBColor(
            red: converted.redComponent,
            green: converted.greenComponent,
            blue: converted.blueComponent,
            alpha: converted.alphaComponent
        )
    }

    private nonisolated static func sanitizedForegroundColor(
        _ color: SRGBColor?,
        fallback: NSColor
    ) -> NSColor {
        guard let color else { return fallback }
        // Avoid very light or pure white unreadable text on white paper cards.
        return color.relativeLuminance > 0.85 ? fallback : color.nsColor
    }
}
