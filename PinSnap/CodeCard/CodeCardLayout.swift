import CoreGraphics
import CoreText
import Foundation

struct CodeCardVisualLine: Equatable, Sendable {
    let sourceLineIndex: Int
    let isContinuation: Bool
    let displayText: String
    let tokens: [CodeHighlightToken]
    let isHighlighted: Bool
    let isBlurred: Bool
    let diffKind: CodeDiffLineKind?
    let opacity: CGFloat
}

struct CodeCardMetrics: Equatable, Sendable {
    let canvasSize: CGSize
    let cardRect: CGRect
    let titleBarRect: CGRect
    let titleBarHeight: CGFloat
    let codeAreaRect: CGRect
    let gutterWidth: CGFloat
    let codeInsetX: CGFloat
    let lineHeight: CGFloat
    let fontSize: CGFloat
    let visualLines: [CodeCardVisualLine]
    let wasLineCountTruncated: Bool
    let totalSourceLines: Int
    let renderedSourceLineCount: Int
    let hasBakedShadow: Bool
    let hasBakedCornerRadius: Bool
    let effectiveExportScale: CGFloat
}

private struct MetricsBuildInput {
    let document: CodeCardDocument
    let cardWidth: CGFloat
    let gutterWidth: CGFloat
    let codeInsetX: CGFloat
    let wrapped: CodeCardWrapResult
    let totalSourceLines: Int
    let requestedScale: CGFloat
}

enum CodeCardLayout {
    static let maxRenderLines = 200
    static let maxVisualLines = 400
    static let maxExpandedCharsPerLine = 500
    static let maxExportPixelDimension = 8192
    static let maxExportPixelCount = PasteboardService.maxImagePixelCount
    static let minAutoCardWidth: CGFloat = 380
    static let maxAutoCardWidth: CGFloat = 960
    static let cornerRadius: CGFloat = 12
    static let cardHorizontalPadding: CGFloat = 20
    static let cardBottomPadding: CGFloat = 18
    static let codeTopPadding: CGFloat = 6
    static let truncationFooterHeight: CGFloat = 24
    static let unfocusedLineOpacity: CGFloat = 0.38

    static func expandTabs(in line: String, tabWidth: Int, maxChars: Int = maxExpandedCharsPerLine) -> String {
        let safeTabWidth = tabWidth <= 2 ? 2 : 4
        var result = ""
        result.reserveCapacity(min(line.utf8.count, maxChars))
        var charCount = 0
        for character in line {
            let remaining = maxChars - charCount
            guard remaining > 0 else { break }
            if character == "\t" {
                let spaces = safeTabWidth - (charCount % safeTabWidth)
                let appendCount = min(spaces, remaining)
                result.append(String(repeating: " ", count: appendCount))
                charCount += appendCount
            } else {
                result.append(character)
                charCount += 1
            }
        }
        return result
    }

    static func compute(document: CodeCardDocument, requestedScale: CGFloat? = nil) -> CodeCardMetrics {
        let style = document.style
        let annotations = document.annotations
        let rawLines = CodeCardDocument.splitLines(document.code)
        let totalSourceLines = rawLines.count
        let cappedLines = Array(rawLines.prefix(maxRenderLines))
        let safeLines = cappedLines.isEmpty ? [""] : cappedLines

        let preparedLines = prepareLines(safeLines, annotations: annotations, tabWidth: style.tabWidth)
        let highlighted = CodeSyntaxHighlighter.highlight(lines: preparedLines, language: document.resolvedLanguage)
        let font = CodeCardFontCatalog.resolveCTFont(named: style.fontName, size: style.fontSize)

        let gutterWidth = computeGutterWidth(
            lineCount: preparedLines.count,
            showLineNumbers: style.showLineNumbers,
            hasDiffLines: annotations.hasAnyDiffLines,
            font: font
        )
        let codeInsetX = gutterWidth > 0 ? gutterWidth + 14 : cardHorizontalPadding
        let cardWidth = computeCardWidth(
            style: style,
            lines: preparedLines,
            codeInsetX: codeInsetX,
            font: font
        )
        let maxTextWidth = max(120, cardWidth - codeInsetX - cardHorizontalPadding)
        let lineHeight = Self.lineHeight(for: style)
        let lineBudget = visualLineBudget(
            document: document,
            cardWidth: cardWidth,
            lineHeight: lineHeight,
            requestedScale: requestedScale
        )
        let wrapped = buildVisualLines(CodeCardWrapRequest(
            preparedLines: preparedLines,
            tokenLines: highlighted,
            annotations: annotations,
            font: font,
            maxTextWidth: maxTextWidth,
            budget: lineBudget
        ))
        let input = MetricsBuildInput(
            document: document,
            cardWidth: cardWidth,
            gutterWidth: gutterWidth,
            codeInsetX: codeInsetX,
            wrapped: wrapped,
            totalSourceLines: totalSourceLines,
            requestedScale: max(1.0, requestedScale ?? style.exportScale.cgFloatValue)
        )
        return assembleMetrics(input)
    }

    private static func prepareLines(
        _ lines: [String],
        annotations: CodeLineAnnotations,
        tabWidth: Int
    ) -> [String] {
        lines.enumerated().map { index, rawLine in
            var line = rawLine
            if annotations.hideDiffMarkers, let first = line.first {
                switch annotations.diffKind(forLine: index) {
                case .added where first == "+": line.removeFirst()
                case .removed where first == "-": line.removeFirst()
                case nil where annotations.hasAnyDiffLines && first == " ": line.removeFirst()
                default: break
                }
            }
            return expandTabs(in: line, tabWidth: tabWidth)
        }
    }

    private static func computeGutterWidth(
        lineCount: Int,
        showLineNumbers: Bool,
        hasDiffLines: Bool,
        font: CTFont
    ) -> CGFloat {
        guard showLineNumbers || hasDiffLines else { return 0 }
        var width: CGFloat = 14
        if showLineNumbers {
            let digits = String(max(1, lineCount)).count
            let sample = String(repeating: "8", count: max(2, digits))
            width += ceil(measureWidth(sample, font: font))
        }
        if hasDiffLines {
            width += ceil(measureWidth("+", font: font)) + 6
        }
        return width
    }

    private static func computeCardWidth(
        style: CodeCardStyle,
        lines: [String],
        codeInsetX: CGFloat,
        font: CTFont
    ) -> CGFloat {
        if let customWidth = style.customCardWidth {
            return ceil(CodeCardStyle.clampedCustomCardWidth(customWidth))
        }
        if let fixedWidth = style.widthMode.fixedCardWidth {
            return ceil(fixedWidth)
        }
        var maxLineWidth: CGFloat = 0
        for line in lines where !line.isEmpty {
            maxLineWidth = max(maxLineWidth, measureWidth(line, font: font))
        }
        let naturalWidth = ceil(codeInsetX + maxLineWidth + cardHorizontalPadding)
        return min(max(naturalWidth, minAutoCardWidth), maxAutoCardWidth)
    }

    private static func assembleMetrics(_ input: MetricsBuildInput) -> CodeCardMetrics {
        let style = input.document.style
        let titleBarHeight = Self.titleBarHeight(for: input.document)
        let lineHeight = Self.lineHeight(for: style)
        let wasTruncated = input.totalSourceLines > input.wrapped.renderedSourceLineCount
        let codeHeight = CGFloat(max(1, input.wrapped.lines.count)) * lineHeight
        let footerHeight = wasTruncated ? truncationFooterHeight : 0
        let cardHeight = ceil(titleBarHeight + codeTopPadding + codeHeight + footerHeight + cardBottomPadding)
        let margin = canvasOuterMargin(for: style)
        let canvasSize = CGSize(width: input.cardWidth + margin * 2, height: cardHeight + margin * 2)
        let cardRect = CGRect(x: margin, y: margin, width: input.cardWidth, height: cardHeight)
        let titleBarRect = CGRect(
            x: cardRect.minX,
            y: cardRect.maxY - titleBarHeight,
            width: cardRect.width,
            height: titleBarHeight
        )
        let codeAreaRect = CGRect(
            x: cardRect.minX,
            y: cardRect.minY + cardBottomPadding + footerHeight,
            width: cardRect.width,
            height: codeHeight
        )
        let hasBakedShadow = style.backgroundStyle.isTransparent && style.padding > 0.5
        let hasBakedCornerRadius = CodeCardStyle.clampedCornerRadius(style.cornerRadius) > 0
        let effectiveScale = clampExportScale(requested: input.requestedScale, canvasSize: canvasSize)
        return CodeCardMetrics(
            canvasSize: canvasSize,
            cardRect: cardRect,
            titleBarRect: titleBarRect,
            titleBarHeight: titleBarHeight,
            codeAreaRect: codeAreaRect,
            gutterWidth: input.gutterWidth,
            codeInsetX: input.codeInsetX,
            lineHeight: lineHeight,
            fontSize: style.fontSize,
            visualLines: input.wrapped.lines,
            wasLineCountTruncated: wasTruncated,
            totalSourceLines: input.totalSourceLines,
            renderedSourceLineCount: input.wrapped.renderedSourceLineCount,
            hasBakedShadow: hasBakedShadow,
            hasBakedCornerRadius: hasBakedCornerRadius,
            effectiveExportScale: effectiveScale
        )
    }

    static func clampExportScale(requested: CGFloat, canvasSize: CGSize) -> CGFloat {
        let safeRequested = max(1.0, requested.isFinite ? requested : 2.0)
        guard canvasSize.width > 0, canvasSize.height > 0 else { return safeRequested }
        let dimScale = min(
            CGFloat(maxExportPixelDimension) / canvasSize.width,
            CGFloat(maxExportPixelDimension) / canvasSize.height
        )
        let areaScale = sqrt(CGFloat(maxExportPixelCount) / (canvasSize.width * canvasSize.height))
        let maxAllowed = max(1.0, min(dimScale, areaScale))
        return min(safeRequested, maxAllowed)
    }

    static func titleBarHeight(for document: CodeCardDocument) -> CGFloat {
        let hasTitle = !document.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (document.style.showTrafficLights || hasTitle) ? 38 : 18
    }

    static func lineHeight(for style: CodeCardStyle) -> CGFloat {
        ceil(style.fontSize * 1.55)
    }

    static func measureWidth(_ text: String, font: CTFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let attrs = [kCTFontAttributeName: font] as CFDictionary
        guard let attrString = CFAttributedStringCreate(nil, text as CFString, attrs) else {
            return 0
        }
        let line = CTLineCreateWithAttributedString(attrString)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}
