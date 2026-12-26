import AppKit

/// Lightweight borderless theme-matched inline gutter rendered directly inside the code card.
/// Matches `CodeCardRenderer.drawGutter` ordering: diff symbol on the left, line number right-aligned.
@MainActor
final class CodeCardInlineGutterView: NSView {
    private weak var textView: CodeEditorTextView?
    var annotations = CodeLineAnnotations()
    var showLineNumbers = true
    var font: NSFont = .monospacedSystemFont(ofSize: 14, weight: .regular)
    var lineNumberColor: NSColor = .secondaryLabelColor
    var diffAddedColor: NSColor = .systemGreen
    var diffRemovedColor: NSColor = .systemRed
    var blurDotColor: NSColor = .systemOrange
    var onSelectLine: ((Int) -> Void)?
    var contextMenuProvider: ((Set<Int>) -> NSMenu)?

    override var isFlipped: Bool { true }

    init(textView: CodeEditorTextView) {
        self.textView = textView
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }
        let nsString = textView.string as NSString
        let inset = textView.textContainerInset
        let hasDiff = annotations.hasAnyDiffLines

        if nsString.length == 0 {
            let lineRect = NSRect(x: 0, y: inset.height, width: bounds.width, height: font.pointSize * 1.55)
            drawRow(lineIndex: 0, in: lineRect, hasDiff: hasDiff)
            return
        }

        let visibleInText = convert(dirtyRect, to: textView).offsetBy(dx: -inset.width, dy: -inset.height)
        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: visibleInText, in: textContainer)
        drawVisibleRows(
            visibleGlyphs: visibleGlyphs,
            textView: textView,
            layoutManager: layoutManager,
            nsString: nsString,
            hasDiff: hasDiff
        )
        let extraRect = layoutManager.extraLineFragmentRect
        if extraRect.height > 0 {
            let converted = convert(extraRect.offsetBy(dx: inset.width, dy: inset.height), from: textView)
            if converted.intersects(dirtyRect) {
                let lastLine = max(0, CodeLineRangeHelper.lineRanges(in: nsString).count - 1)
                drawRow(
                    lineIndex: lastLine,
                    in: NSRect(x: 0, y: converted.minY, width: bounds.width, height: max(1, converted.height)),
                    hasDiff: hasDiff
                )
            }
        }
    }

    private func drawVisibleRows(
        visibleGlyphs: NSRange,
        textView: CodeEditorTextView,
        layoutManager: NSLayoutManager,
        nsString: NSString,
        hasDiff: Bool
    ) {
        let inset = textView.textContainerInset
        let totalGlyphs = layoutManager.numberOfGlyphs
        guard visibleGlyphs.length > 0, visibleGlyphs.location < totalGlyphs else { return }
        var lineIndex = CodeLineRangeHelper.lineIndex(
            atUTF16Offset: layoutManager.characterIndexForGlyph(at: visibleGlyphs.location),
            in: nsString
        )
        var glyphIndex = visibleGlyphs.location
        let upperBound = min(NSMaxRange(visibleGlyphs), totalGlyphs)
        while glyphIndex < upperBound {
            let charIdx = layoutManager.characterIndexForGlyph(at: glyphIndex)
            let charRange = nsString.lineRange(for: NSRange(location: charIdx, length: 0))
            let lineGlyphs = layoutManager.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
            guard lineGlyphs.length > 0, lineGlyphs.location < totalGlyphs else {
                lineIndex += 1
                glyphIndex += 1
                continue
            }
            let firstFrag = layoutManager.lineFragmentRect(forGlyphAt: lineGlyphs.location, effectiveRange: nil)
            let converted = convert(firstFrag.offsetBy(dx: inset.width, dy: inset.height), from: textView)
            drawRow(
                lineIndex: lineIndex,
                in: NSRect(x: 0, y: converted.minY, width: bounds.width, height: max(1, converted.height)),
                hasDiff: hasDiff
            )
            lineIndex += 1
            glyphIndex = max(glyphIndex + 1, NSMaxRange(lineGlyphs))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let textView else { return }
        let local = convert(event.locationInWindow, from: nil)
        let textPoint = textView.convert(local, from: self)
        let line = textView.lineIndex(at: textPoint)
        onSelectLine?(line)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let textView else { return nil }
        let local = convert(event.locationInWindow, from: nil)
        let textPoint = textView.convert(local, from: self)
        let line = textView.lineIndex(at: textPoint)
        return contextMenuProvider?([line])
    }

    private func drawRow(lineIndex: Int, in rect: NSRect, hasDiff: Bool) {
        let diffKind = annotations.diffKind(forLine: lineIndex)
        let alpha: CGFloat = (!annotations.shouldDimOtherLines || annotations.isFocused(line: lineIndex))
            ? 1.0
            : CodeCardLayout.unfocusedLineOpacity

        if hasDiff, let diffKind {
            let symbol = diffKind == .added ? "+" : "-"
            let color = (diffKind == .added ? diffAddedColor : diffRemovedColor).withAlphaComponent(alpha)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = (symbol as NSString).size(withAttributes: attrs)
            (symbol as NSString).draw(
                at: NSPoint(x: 10, y: rect.midY - size.height * 0.5),
                withAttributes: attrs
            )
        }

        if annotations.blurredLines.contains(lineIndex) {
            blurDotColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: 4, y: rect.midY - 2.5, width: 5, height: 5)).fill()
        }

        if showLineNumbers {
            let numberText = "\(lineIndex + 1)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: lineNumberColor.withAlphaComponent(alpha)
            ]
            let size = numberText.size(withAttributes: attrs)
            numberText.draw(
                at: NSPoint(x: rect.width - 2 - size.width, y: rect.midY - size.height * 0.5),
                withAttributes: attrs
            )
        }
    }
}
