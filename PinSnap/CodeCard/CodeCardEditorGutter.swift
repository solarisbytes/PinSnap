import AppKit

enum CodeGutterAction {
    case highlight
    case blur
    case diffAdded
    case diffRemoved
    case toggleDimOthers
    case toggleHideDiffMarkers
    case clear
    case clearAll
}

/// Computes line ranges and indexes from real UTF-16 newline boundaries (`\r\n` / `\n` / `\r`) to avoid selection
/// offsets caused by CRLF normalization.
enum CodeLineRangeHelper {
    static func lineRanges(in text: NSString, limit: Int = .max) -> [NSRange] {
        var ranges: [NSRange] = []
        var lineStart = 0
        var cursor = 0
        let length = text.length
        while cursor < length, ranges.count < limit {
            let unit = text.character(at: cursor)
            if unit == 0x0D {
                ranges.append(NSRange(location: lineStart, length: cursor - lineStart))
                cursor += (cursor + 1 < length && text.character(at: cursor + 1) == 0x0A) ? 2 : 1
                lineStart = cursor
            } else if unit == 0x0A {
                ranges.append(NSRange(location: lineStart, length: cursor - lineStart))
                cursor += 1
                lineStart = cursor
            } else {
                cursor += 1
            }
        }
        if ranges.count < limit {
            ranges.append(NSRange(location: lineStart, length: length - lineStart))
        }
        return ranges
    }

    static func lineIndex(atUTF16Offset offset: Int, in text: NSString) -> Int {
        let clamped = max(0, min(offset, text.length))
        var line = 0
        var cursor = 0
        while cursor < clamped {
            let unit = text.character(at: cursor)
            if unit == 0x0D {
                line += 1
                if cursor + 1 < text.length, text.character(at: cursor + 1) == 0x0A {
                    if cursor + 1 >= clamped { break }
                    cursor += 2
                } else {
                    cursor += 1
                }
            } else if unit == 0x0A {
                line += 1
                cursor += 1
            } else {
                cursor += 1
            }
        }
        return line
    }

    static func selectedLineIndices(for range: NSRange, in text: NSString) -> Set<Int> {
        let length = text.length
        guard length > 0 else { return [0] }
        let startLocation = max(0, min(range.location, length))
        let endLocation = range.length > 0
            ? max(startLocation, min(range.location + range.length - 1, length - 1))
            : startLocation
        let startLine = lineIndex(atUTF16Offset: startLocation, in: text)
        let endLine = lineIndex(atUTF16Offset: endLocation, in: text)
        return Set(min(startLine, endLine) ... max(startLine, endLine))
    }
}

@MainActor
final class CodeEditorTextView: NSTextView {
    private let editorUndoManager = UndoManager()
    var onDropFileURLs: (([URL]) -> Void)?
    var contextMenuProvider: ((Set<Int>) -> NSMenu)?
    var lastTypographySignature: String?
    var showsInlineBlurBadge = false {
        didSet { needsDisplay = true }
    }

    var lineBackdrops: [CodeCardLineBackdrop] = [] {
        didSet { needsDisplay = true }
    }

    var placeholderText = "" {
        didSet { needsDisplay = true }
    }

    var placeholderColor: NSColor = .secondaryLabelColor {
        didSet { needsDisplay = true }
    }

    var blurBadgeColor: NSColor = .systemOrange {
        didSet { needsDisplay = true }
    }

    override var undoManager: UndoManager? { editorUndoManager }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        registerForDraggedTypes([.fileURL])
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if showsInlineBlurBadge {
            drawInlineBlurBadges(in: rect)
        }
        if string.isEmpty, !hasMarkedText(), !placeholderText.isEmpty {
            let inset = textContainerInset
            let linePadding = textContainer?.lineFragmentPadding ?? 0
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                .foregroundColor: placeholderColor
            ]
            (placeholderText as NSString).draw(
                at: NSPoint(x: inset.width + linePadding, y: inset.height),
                withAttributes: attrs
            )
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let localPoint = convert(event.locationInWindow, from: nil)
        let targetLines = targetLinesForContextMenu(at: localPoint)
        return contextMenuProvider?(targetLines) ?? super.menu(for: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !Self.droppedFileURLs(from: sender).isEmpty { return .copy }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = Self.droppedFileURLs(from: sender)
        if !urls.isEmpty {
            onDropFileURLs?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    func selectLines(from startLine: Int, to endLine: Int) {
        let nsString = string as NSString
        let ranges = CodeLineRangeHelper.lineRanges(in: nsString)
        guard !ranges.isEmpty else { return }
        let low = max(0, min(startLine, endLine))
        let high = min(ranges.count - 1, max(startLine, endLine))
        guard low <= high else { return }
        let startOffset = ranges[low].location
        let endOffset = NSMaxRange(ranges[high])
        setSelectedRange(NSRange(location: startOffset, length: max(0, endOffset - startOffset)))
    }

    func lineIndex(at localPoint: NSPoint) -> Int {
        guard let layoutManager, let textContainer else { return 0 }
        let nsString = string as NSString
        guard nsString.length > 0 else { return 0 }
        let containerPoint = NSPoint(
            x: max(0, localPoint.x - textContainerInset.width),
            y: max(0, localPoint.y - textContainerInset.height)
        )
        let extraRect = layoutManager.extraLineFragmentRect
        if extraRect.height > 0, containerPoint.y >= extraRect.minY {
            return max(0, CodeLineRangeHelper.lineRanges(in: nsString).count - 1)
        }
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        let charIndex = min(layoutManager.characterIndexForGlyph(at: glyphIndex), nsString.length)
        return CodeLineRangeHelper.lineIndex(atUTF16Offset: charIndex, in: nsString)
    }

    private func targetLinesForContextMenu(at localPoint: NSPoint) -> Set<Int> {
        let hitLine = lineIndex(at: localPoint)
        let current = CodeLineRangeHelper.selectedLineIndices(for: selectedRange(), in: string as NSString)
        if current.contains(hitLine), current.count > 1 {
            return current
        }
        return [hitLine]
    }

    private func drawInlineBlurBadges(in dirtyRect: NSRect) {
        guard !lineBackdrops.isEmpty, let layoutManager, let textContainer else { return }
        let nsString = string as NSString
        let ranges = CodeLineRangeHelper.lineRanges(in: nsString)
        let inset = textContainerInset
        for backdrop in lineBackdrops where backdrop.isBlurred {
            guard backdrop.lineIndex >= 0, backdrop.lineIndex < ranges.count else { continue }
            let lineRect = visualRect(
                for: ranges[backdrop.lineIndex],
                layoutManager: layoutManager,
                textContainer: textContainer,
                textLength: nsString.length,
                inset: inset
            )
            let fullBand = NSRect(x: 0, y: lineRect.minY, width: bounds.width, height: max(1, lineRect.height))
            guard fullBand.intersects(dirtyRect) else { continue }
            drawBlurBadge(in: fullBand)
        }
    }

    func visualRect(
        for lineRange: NSRange,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        textLength: Int,
        inset: NSSize
    ) -> NSRect {
        if lineRange.location == textLength {
            let extra = layoutManager.extraLineFragmentRect
            if extra.height > 0 {
                return extra.offsetBy(dx: inset.width, dy: inset.height)
            }
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
        guard glyphs.length > 0 else {
            let safeIndex = min(lineRange.location, max(0, textLength - 1))
            let fallbackGlyph = layoutManager.glyphIndexForCharacter(at: safeIndex)
            let rect = layoutManager.lineFragmentRect(forGlyphAt: fallbackGlyph, effectiveRange: nil)
            return rect.offsetBy(dx: inset.width, dy: inset.height)
        }
        return layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            .offsetBy(dx: inset.width, dy: inset.height)
    }

    private func drawBlurBadge(in band: NSRect) {
        let badgeText = L10n.tr("codeCard.line.blurBadge") as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .semibold),
            .foregroundColor: blurBadgeColor
        ]
        let textSize = badgeText.size(withAttributes: attrs)
        let pillWidth = textSize.width + 10
        let pillHeight = min(band.height - 2, textSize.height + 3)
        let pillRect = NSRect(
            x: band.maxX - pillWidth - 10,
            y: band.midY - pillHeight * 0.5,
            width: pillWidth,
            height: pillHeight
        )
        let path = NSBezierPath(roundedRect: pillRect, xRadius: pillHeight * 0.5, yRadius: pillHeight * 0.5)
        blurBadgeColor.withAlphaComponent(0.16).setFill()
        path.fill()
        badgeText.draw(
            at: NSPoint(x: pillRect.midX - textSize.width * 0.5, y: pillRect.midY - textSize.height * 0.5),
            withAttributes: attrs
        )
    }

    static func droppedFileURLs(from sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }
}

struct CodeCardLineBackdrop {
    let lineIndex: Int
    let fillColor: NSColor
    let accentColor: NSColor?
    let isBlurred: Bool
}
