import AppKit

/// Applies syntax highlighting and line-annotation styling to `CodeEditorTextView` using
/// `NSLayoutManager` temporary attributes so the undo stack, copy pasteboard, and IME marked text remain untouched.
@MainActor
enum CodeCardSyntaxStyler {
    static func apply(
        to textView: CodeEditorTextView,
        document: CodeCardDocument,
        gutterView: CodeCardInlineGutterView?,
        shellView: CodeCardShellView?,
        forceTypography: Bool = false
    ) {
        let style = document.style
        let theme = style.windowChromeStyle.resolvedContentTheme(for: style.theme)
        let font = CodeCardFontCatalog.resolveNSFont(named: style.fontName, size: style.fontSize)
        let lineHeight = CodeCardLayout.lineHeight(for: style)
        let paragraph = makeParagraphStyle(lineHeight: lineHeight, font: font, tabWidth: style.tabWidth)

        textView.font = font
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: theme.foreground.nsColor,
            .paragraphStyle: paragraph
        ]
        textView.insertionPointColor = theme.foreground.nsColor
        textView.placeholderText = L10n.tr("codeCard.code.placeholder")
        textView.placeholderColor = theme.lineNumber.nsColor.withAlphaComponent(0.75)

        let signature = "\(style.fontName)|\(style.fontSize)|\(style.tabWidth)"
        if !textView.hasMarkedText(), forceTypography || textView.lastTypographySignature != signature {
            applyParagraphAndFontToStorage(textView, font: font, paragraph: paragraph)
            textView.lastTypographySignature = signature
        }

        applyTemporaryHighlights(textView, document: document, theme: theme)
        let backdrops = makeLineBackdrops(document: document, theme: theme)
        textView.showsInlineBlurBadge = !style.showLineNumbers && !document.annotations.hasAnyDiffLines
        textView.lineBackdrops = backdrops
        shellView?.lineBackdrops = backdrops
        syncGutter(gutterView, document: document, theme: theme, font: font)
    }

    static func makeContextMenu(
        for lines: Set<Int>,
        annotations: CodeLineAnnotations,
        target: AnyObject,
        actions: CodeCardAnnotationMenuActions
    ) -> NSMenu {
        CodeCardContextMenuBuilder.build(for: lines, annotations: annotations, target: target, actions: actions)
    }

    private static func makeParagraphStyle(
        lineHeight: CGFloat,
        font: NSFont,
        tabWidth: Int
    ) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        style.defaultTabInterval = max(12, spaceWidth * CGFloat(tabWidth <= 2 ? 2 : 4))
        style.tabStops = []
        return style
    }

    private static func applyParagraphAndFontToStorage(
        _ textView: CodeEditorTextView,
        font: NSFont,
        paragraph: NSParagraphStyle
    ) {
        guard let storage = textView.textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        guard fullRange.length > 0 else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
        let undoManager = textView.undoManager
        undoManager?.disableUndoRegistration()
        defer { undoManager?.enableUndoRegistration() }
        storage.beginEditing()
        storage.addAttributes(attrs, range: fullRange)
        storage.endEditing()
    }

    private static func applyTemporaryHighlights(
        _ textView: CodeEditorTextView,
        document: CodeCardDocument,
        theme: CodeCardTheme
    ) {
        guard let layoutManager = textView.layoutManager else { return }
        let text = textView.string as NSString
        let fullRange = NSRange(location: 0, length: text.length)
        guard fullRange.length > 0 else { return }

        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)
        layoutManager.removeTemporaryAttribute(.strikethroughStyle, forCharacterRange: fullRange)
        layoutManager.setTemporaryAttributes([.foregroundColor: theme.foreground.nsColor], forCharacterRange: fullRange)

        let lineRanges = CodeLineRangeHelper.lineRanges(in: text)
        let maxLines = min(lineRanges.count, CodeCardLayout.maxRenderLines)
        let maxChars = CodeCardLayout.maxExpandedCharsPerLine
        let slices = (0 ..< maxLines).map { index -> String in
            let range = lineRanges[index]
            return text.substring(with: NSRange(location: range.location, length: min(range.length, maxChars)))
        }
        let tokenLines = CodeSyntaxHighlighter.highlight(lines: slices, language: document.resolvedLanguage)
        let annotations = document.annotations
        for lineIndex in 0 ..< maxLines {
            let lineRange = lineRanges[lineIndex]
            let alpha: CGFloat = (!annotations.shouldDimOtherLines || annotations.isFocused(line: lineIndex))
                ? 1.0 : CodeCardLayout.unfocusedLineOpacity
            applyLineTokens(lineRange, tokenLines[lineIndex], alpha: alpha, theme: theme, lm: layoutManager)
            applyHiddenDiffPrefix(lineRange, lineIndex, text: text, document: document, lm: layoutManager)
        }
    }

    private static func applyLineTokens(
        _ range: NSRange,
        _ tokens: [CodeHighlightToken],
        alpha: CGFloat,
        theme: CodeCardTheme,
        lm layoutManager: NSLayoutManager
    ) {
        if alpha < 1.0, range.length > 0 {
            layoutManager.addTemporaryAttribute(
                .foregroundColor,
                value: theme.foreground.nsColor.withAlphaComponent(alpha),
                forCharacterRange: range
            )
        }
        for token in tokens {
            let targetRange = NSRange(location: range.location + token.range.location, length: token.range.length)
            guard NSMaxRange(targetRange) <= NSMaxRange(range), targetRange.length > 0 else { continue }
            let color = theme.color(for: token.kind).nsColor.withAlphaComponent(alpha)
            layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: targetRange)
        }
    }

    private static func applyHiddenDiffPrefix(
        _ lineRange: NSRange,
        _ lineIndex: Int,
        text: NSString,
        document: CodeCardDocument,
        lm layoutManager: NSLayoutManager
    ) {
        let annotations = document.annotations
        guard annotations.hideDiffMarkers, annotations.hasAnyDiffLines, lineRange.length > 0 else { return }
        let firstUnit = text.character(at: lineRange.location)
        let shouldHint: Bool = switch annotations.diffKind(forLine: lineIndex) {
        case .added: firstUnit == 0x2B
        case .removed: firstUnit == 0x2D
        case nil: firstUnit == 0x20
        }
        guard shouldHint else { return }
        let prefixRange = NSRange(location: lineRange.location, length: 1)
        let theme = document.style.windowChromeStyle.resolvedContentTheme(for: document.style.theme)
        layoutManager.addTemporaryAttribute(
            .foregroundColor,
            value: theme.lineNumber.nsColor.withAlphaComponent(0.32),
            forCharacterRange: prefixRange
        )
        layoutManager.addTemporaryAttribute(
            .strikethroughStyle,
            value: NSUnderlineStyle.single.rawValue,
            forCharacterRange: prefixRange
        )
    }

    private static func makeLineBackdrops(
        document: CodeCardDocument,
        theme: CodeCardTheme
    ) -> [CodeCardLineBackdrop] {
        let annotations = document.annotations
        guard annotations.hasAnyFocusOrDiffMarks else { return [] }
        var indices = annotations.highlightedLines
        indices.formUnion(annotations.blurredLines)
        indices.formUnion(annotations.diffAddedLines)
        indices.formUnion(annotations.diffRemovedLines)
        return indices.sorted().compactMap { index in
            let isBlurred = annotations.blurredLines.contains(index)
            if let diffKind = annotations.diffKind(forLine: index) {
                let fill = (diffKind == .added ? theme.diffAddedFill : theme.diffRemovedFill).nsColor
                let accent = (diffKind == .added ? theme.diffAddedGutter : theme.diffRemovedGutter).nsColor
                return CodeCardLineBackdrop(
                    lineIndex: index,
                    fillColor: fill,
                    accentColor: accent,
                    isBlurred: isBlurred
                )
            }
            if annotations.highlightedLines.contains(index) {
                return CodeCardLineBackdrop(
                    lineIndex: index,
                    fillColor: theme.highlightLineFill.nsColor,
                    accentColor: theme.highlightAccentBar.nsColor,
                    isBlurred: isBlurred
                )
            }
            if isBlurred {
                return CodeCardLineBackdrop(
                    lineIndex: index,
                    fillColor: NSColor.systemOrange.withAlphaComponent(0.11),
                    accentColor: NSColor.systemOrange.withAlphaComponent(0.85),
                    isBlurred: true
                )
            }
            return nil
        }
    }

    private static func syncGutter(
        _ gutterView: CodeCardInlineGutterView?,
        document: CodeCardDocument,
        theme: CodeCardTheme,
        font: NSFont
    ) {
        guard let gutterView else { return }
        gutterView.annotations = document.annotations
        gutterView.showLineNumbers = document.style.showLineNumbers
        gutterView.font = font
        gutterView.lineNumberColor = theme.lineNumber.nsColor
        gutterView.diffAddedColor = theme.diffAddedGutter.nsColor
        gutterView.diffRemovedColor = theme.diffRemovedGutter.nsColor
        gutterView.needsDisplay = true
    }
}

@MainActor
private enum CodeCardContextMenuBuilder {
    static func build(
        for lines: Set<Int>,
        annotations: CodeLineAnnotations,
        target: AnyObject,
        actions: CodeCardAnnotationMenuActions
    ) -> NSMenu {
        let menu = NSMenu()
        func subsetState(_ set: Set<Int>) -> NSControl.StateValue {
            (!lines.isEmpty && lines.isSubset(of: set)) ? .on : .off
        }
        menu.addItem(item(
            "codeCard.line.highlight",
            target: target,
            action: actions.highlight,
            state: subsetState(annotations.highlightedLines)
        ))
        menu.addItem(item(
            "codeCard.line.blur",
            target: target,
            action: actions.blur,
            state: subsetState(annotations.blurredLines)
        ))
        menu.addItem(item(
            "codeCard.diff.add",
            target: target,
            action: actions.diffAdd,
            state: subsetState(annotations.diffAddedLines)
        ))
        menu.addItem(item(
            "codeCard.diff.remove",
            target: target,
            action: actions.diffRemove,
            state: subsetState(annotations.diffRemovedLines)
        ))
        menu.addItem(.separator())
        let dimState: NSControl.StateValue = annotations.dimUnfocusedLines ? .on : .off
        menu.addItem(item("codeCard.line.dimOthers", target: target, action: actions.toggleDimOthers, state: dimState))
        if annotations.hasAnyDiffLines {
            let hideState: NSControl.StateValue = annotations.hideDiffMarkers ? .on : .off
            menu.addItem(item(
                "codeCard.diff.hideMarkers",
                target: target,
                action: actions.toggleHideDiffMarkers,
                state: hideState
            ))
        }
        menu.addItem(.separator())
        let clearItem = item("codeCard.line.clear", target: target, action: actions.clear, state: .off)
        clearItem.isEnabled = annotations.hasAnyMark(in: lines)
        menu.addItem(clearItem)
        if annotations.hasAnyFocusOrDiffMarks {
            menu.addItem(item("codeCard.line.clearAll", target: target, action: actions.clearAll, state: .off))
        }
        return menu
    }

    private static func item(
        _ key: String,
        target: AnyObject,
        action: Selector,
        state: NSControl.StateValue
    ) -> NSMenuItem {
        let menuItem = NSMenuItem(title: L10n.tr(key), action: action, keyEquivalent: "")
        menuItem.target = target
        menuItem.state = state
        return menuItem
    }
}

struct CodeCardAnnotationMenuActions {
    let highlight: Selector
    let blur: Selector
    let diffAdd: Selector
    let diffRemove: Selector
    let toggleDimOthers: Selector
    let toggleHideDiffMarkers: Selector
    let clear: Selector
    let clearAll: Selector
}
