import AppKit

enum CodeGutterAction {
    case highlight
    case blur
    case diffAdded
    case diffRemoved
    case clear
}

/// Computes line ranges and indexes from real UTF-16 newline boundaries (`\r\n` / `\n` / `\r`) to avoid selection
/// offsets caused by CRLF normalization.
enum CodeLineRangeHelper {
    static func lineRanges(in text: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var lineStart = 0
        var cursor = 0
        let length = text.length
        while cursor < length {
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
        ranges.append(NSRange(location: lineStart, length: length - lineStart))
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

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !droppedFileURLs(from: sender).isEmpty { return .copy }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFileURLs(from: sender)
        if !urls.isEmpty {
            onDropFileURLs?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func droppedFileURLs(from sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }
}

@MainActor
final class CodeLineGutterRulerView: NSRulerView {
    private weak var textView: NSTextView?
    var annotations = CodeLineAnnotations()
    var onApplyAnnotation: ((CodeGutterAction, Set<Int>) -> Void)?
    var selectedLinesProvider: (() -> Set<Int>)?
    private var dragAnchorLine: Int?
    private var menuTargetLines: Set<Int> = []

    init(scrollView: NSScrollView, orientation: NSRulerView.Orientation, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: orientation)
        ruleThickness = 46
        clientView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleInvalidate),
            name: NSText.didChangeNotification,
            object: textView
        )
        center.addObserver(
            self,
            selector: #selector(handleInvalidate),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        center.addObserver(
            self,
            selector: #selector(handleInvalidate),
            name: NSView.frameDidChangeNotification,
            object: textView
        )
    }

    @available(*, unavailable)
    required init(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.textBackgroundColor.blended(withFraction: 0.05, of: .labelColor)?.setFill()
        rect.fill()
        guard let textView, let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        let nsString = textView.string as NSString
        let inset = textView.textContainerInset
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        if nsString.length == 0 {
            let lineRect = convert(CGRect(x: 0, y: inset.height, width: ruleThickness, height: 15), from: textView)
            drawBadge(forLine: 0, rect: CGRect(x: 0, y: lineRect.minY, width: ruleThickness, height: 15), attrs: attrs)
            return
        }
        drawVisibleLineBadges(
            textView: textView,
            layoutManager: layoutManager,
            textContainer: textContainer,
            nsString: nsString,
            attrs: attrs
        )
    }

    private func drawVisibleLineBadges(
        textView: NSTextView,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        nsString: NSString,
        attrs: [NSAttributedString.Key: Any]
    ) {
        let inset = textView.textContainerInset
        let containerVisible = textView.visibleRect.offsetBy(dx: -inset.width, dy: -inset.height)
        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: containerVisible, in: textContainer)
        var lineNumber = CodeLineRangeHelper.lineIndex(
            atUTF16Offset: layoutManager.characterIndexForGlyph(at: visibleGlyphs.location),
            in: nsString
        )
        var glyphIndex = visibleGlyphs.location
        while glyphIndex < NSMaxRange(visibleGlyphs) {
            let charIdx = layoutManager.characterIndexForGlyph(at: glyphIndex)
            let charRange = nsString.lineRange(for: NSRange(location: charIdx, length: 0))
            let lineGlyphs = layoutManager.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
            let lineRect = layoutManager.boundingRect(forGlyphRange: lineGlyphs, in: textContainer)
            let converted = convert(lineRect.offsetBy(dx: inset.width, dy: inset.height), from: textView)
            drawBadge(
                forLine: lineNumber,
                rect: CGRect(x: 0, y: converted.minY, width: ruleThickness, height: max(14, converted.height)),
                attrs: attrs
            )
            lineNumber += 1
            glyphIndex = max(glyphIndex + 1, NSMaxRange(lineGlyphs))
        }
        let extraRect = layoutManager.extraLineFragmentRect
        if extraRect.height > 0 {
            let converted = convert(extraRect.offsetBy(dx: inset.width, dy: inset.height), from: textView)
            let lastLine = max(0, CodeLineRangeHelper.lineRanges(in: nsString).count - 1)
            drawBadge(
                forLine: lastLine,
                rect: CGRect(x: 0, y: converted.minY, width: ruleThickness, height: max(14, converted.height)),
                attrs: attrs
            )
        }
    }

    private func drawBadge(forLine lineIndex: Int, rect: CGRect, attrs: [NSAttributedString.Key: Any]) {
        if annotations.diffAddedLines.contains(lineIndex) {
            NSColor.systemGreen.withAlphaComponent(0.28).setFill()
            rect.fill()
        } else if annotations.diffRemovedLines.contains(lineIndex) {
            NSColor.systemRed.withAlphaComponent(0.28).setFill()
            rect.fill()
        } else if annotations.highlightedLines.contains(lineIndex) {
            NSColor.systemBlue.withAlphaComponent(0.28).setFill()
            rect.fill()
        }
        if annotations.blurredLines.contains(lineIndex) {
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: CGRect(x: 4, y: rect.midY - 3, width: 6, height: 6)).fill()
        }
        let label = "\(lineIndex + 1)" as NSString
        let size = label.size(withAttributes: attrs)
        label.draw(
            at: CGPoint(x: rect.width - size.width - 6, y: rect.midY - size.height * 0.5),
            withAttributes: attrs
        )
    }

    override func mouseDown(with event: NSEvent) {
        let line = hitLine(atY: convert(event.locationInWindow, from: nil).y)
        dragAnchorLine = line
        selectLines(from: line, to: line)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor = dragAnchorLine else { return }
        selectLines(from: anchor, to: hitLine(atY: convert(event.locationInWindow, from: nil).y))
    }

    override func mouseUp(with event: NSEvent) {
        guard let anchor = dragAnchorLine else { return }
        let end = hitLine(atY: convert(event.locationInWindow, from: nil).y)
        dragAnchorLine = nil
        let targetLines = Set(min(anchor, end) ... max(anchor, end))
        onApplyAnnotation?(.highlight, targetLines)
    }

    override func rightMouseDown(with event: NSEvent) {
        let line = hitLine(atY: convert(event.locationInWindow, from: nil).y)
        let selected = selectedLinesProvider?() ?? []
        menuTargetLines = selected.contains(line) && !selected.isEmpty ? selected : Set([line])
        let menu = NSMenu()
        menu.addItem(makeMenuItem(L10n.tr("codeCard.line.highlight"), #selector(menuHighlight)))
        menu.addItem(makeMenuItem(L10n.tr("codeCard.line.blur"), #selector(menuBlur)))
        menu.addItem(makeMenuItem("Diff +", #selector(menuDiffAdd)))
        menu.addItem(makeMenuItem("Diff -", #selector(menuDiffRemove)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(L10n.tr("codeCard.line.clear"), #selector(menuClear)))
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    func selectLines(from startLine: Int, to endLine: Int) {
        guard let textView else { return }
        let nsString = textView.string as NSString
        let ranges = CodeLineRangeHelper.lineRanges(in: nsString)
        guard !ranges.isEmpty else { return }
        let low = max(0, min(startLine, endLine))
        let high = min(ranges.count - 1, max(startLine, endLine))
        guard low <= high else { return }
        let startOffset = ranges[low].location
        let endOffset = NSMaxRange(ranges[high])
        textView.setSelectedRange(NSRange(location: startOffset, length: max(0, endOffset - startOffset)))
    }

    private func hitLine(atY viewY: CGFloat) -> Int {
        guard let textView, let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return 0 }
        let nsString = textView.string as NSString
        let pointInText = textView.convert(NSPoint(x: 0, y: viewY), from: self)
        let containerPoint = NSPoint(x: 0, y: max(0, pointInText.y - textView.textContainerInset.height))
        let extraRect = layoutManager.extraLineFragmentRect
        if extraRect.height > 0, containerPoint.y >= extraRect.minY {
            return max(0, CodeLineRangeHelper.lineRanges(in: nsString).count - 1)
        }
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        let charIndex = min(layoutManager.characterIndexForGlyph(at: glyphIndex), nsString.length)
        return CodeLineRangeHelper.lineIndex(atUTF16Offset: charIndex, in: nsString)
    }

    private func makeMenuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }
}

extension CodeLineGutterRulerView {
    @objc
    private func handleInvalidate() { needsDisplay = true }
    @objc
    private func menuHighlight() { onApplyAnnotation?(.highlight, menuTargetLines) }
    @objc
    private func menuBlur() { onApplyAnnotation?(.blur, menuTargetLines) }
    @objc
    private func menuDiffAdd() { onApplyAnnotation?(.diffAdded, menuTargetLines) }
    @objc
    private func menuDiffRemove() { onApplyAnnotation?(.diffRemoved, menuTargetLines) }
    @objc
    private func menuClear() { onApplyAnnotation?(.clear, menuTargetLines) }
}
