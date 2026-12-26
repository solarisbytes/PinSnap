import CoreGraphics
import CoreText
import Foundation

struct CodeCardWrapRequest {
    let preparedLines: [String]
    let tokenLines: [[CodeHighlightToken]]
    let annotations: CodeLineAnnotations
    let font: CTFont
    let maxTextWidth: CGFloat
    let budget: Int
}

struct CodeCardShadowSpec {
    let blur: CGFloat
    let offsetY: CGFloat
    let strength: CGFloat
}

struct CodeCardWrapResult {
    let lines: [CodeCardVisualLine]
    let renderedSourceLineCount: Int
}

extension CodeCardLayout {
    static func shadowSpec(for style: CodeCardStyle) -> CodeCardShadowSpec {
        CodeCardShadowSpec(
            blur: min(max(style.padding * 0.65, 10), 34),
            offsetY: -min(max(style.padding * 0.25, 4), 16),
            strength: style.backgroundStyle.isTransparent ? 0.32 : 0.42
        )
    }

    static func canvasOuterMargin(for style: CodeCardStyle) -> CGFloat {
        guard style.padding > 0.5 else { return 0 }
        let padding = ceil(style.padding)
        guard style.backgroundStyle.isTransparent else { return padding }
        let shadow = shadowSpec(for: style)
        return max(padding, ceil(shadow.blur - shadow.offsetY + 8))
    }

    static func visualLineBudget(
        document: CodeCardDocument,
        cardWidth: CGFloat,
        lineHeight: CGFloat,
        requestedScale: CGFloat?
    ) -> Int {
        let style = document.style
        let scale = max(1.0, requestedScale ?? style.exportScale.cgFloatValue)
        let margin = canvasOuterMargin(for: style)
        let canvasWidth = cardWidth + margin * 2
        let maxByDimension = CGFloat(maxExportPixelDimension) / scale
        let maxByArea = CGFloat(maxExportPixelCount) / (canvasWidth * scale * scale)
        let maxCanvasHeight = min(maxByDimension, maxByArea)

        let reservedOverhead = titleBarHeight(for: document) + codeTopPadding + cardBottomPadding
            + truncationFooterHeight + margin * 2 + 4
        let availableCodeHeight = max(lineHeight, maxCanvasHeight - reservedOverhead)
        let budget = Int(floor(availableCodeHeight / lineHeight))
        return max(1, min(maxVisualLines, budget))
    }

    static func buildVisualLines(_ request: CodeCardWrapRequest) -> CodeCardWrapResult {
        let annotations = request.annotations
        let shouldDim = annotations.shouldDimOtherLines
        var result: [CodeCardVisualLine] = []
        result.reserveCapacity(min(request.preparedLines.count, request.budget))
        for index in request.preparedLines.indices {
            let line = request.preparedLines[index]
            let tokens = index < request.tokenLines.count ? request.tokenLines[index] : []
            let isHighlighted = annotations.highlightedLines.contains(index)
            let isBlurred = annotations.blurredLines.contains(index)
            let diffKind = annotations.diffKind(forLine: index)
            let opacity: CGFloat = (shouldDim && !annotations.isFocused(line: index)) ? unfocusedLineOpacity : 1.0
            let segments = wrapLine(line, font: request.font, maxWidth: request.maxTextWidth)
            if !result.isEmpty, result.count + segments.count > request.budget {
                return CodeCardWrapResult(lines: result, renderedSourceLineCount: index)
            }
            for (segIndex, segRange) in segments.enumerated() {
                if result.count >= request.budget {
                    return CodeCardWrapResult(lines: result, renderedSourceLineCount: max(1, index + 1))
                }
                result.append(CodeCardVisualLine(
                    sourceLineIndex: index,
                    isContinuation: segIndex > 0,
                    displayText: (line as NSString).substring(with: segRange),
                    tokens: sliceTokens(tokens, to: segRange),
                    isHighlighted: isHighlighted,
                    isBlurred: isBlurred,
                    diffKind: diffKind,
                    opacity: opacity
                ))
            }
        }
        return CodeCardWrapResult(lines: result, renderedSourceLineCount: request.preparedLines.count)
    }

    private static func wrapLine(_ line: String, font: CTFont, maxWidth: CGFloat) -> [NSRange] {
        let nsLine = line as NSString
        let totalLength = nsLine.length
        guard totalLength > 0 else { return [NSRange(location: 0, length: 0)] }
        if measureWidth(line, font: font) <= maxWidth {
            return [NSRange(location: 0, length: totalLength)]
        }
        let boundaries = computeComposedBoundaries(in: nsLine)
        var segments: [NSRange] = []
        var startIdx = 0
        while startIdx < boundaries.count - 1 {
            let startOffset = boundaries[startIdx]
            let bestIdx = maxFittingBoundary(
                nsLine: nsLine,
                boundaries: boundaries,
                startIdx: startIdx,
                font: font,
                maxWidth: maxWidth
            )
            let nextIdx = max(bestIdx, startIdx + 1)
            segments.append(NSRange(location: startOffset, length: boundaries[nextIdx] - startOffset))
            startIdx = nextIdx
        }
        return segments
    }

    private static func maxFittingBoundary(
        nsLine: NSString,
        boundaries: [Int],
        startIdx: Int,
        font: CTFont,
        maxWidth: CGFloat
    ) -> Int {
        let startOffset = boundaries[startIdx]
        var low = startIdx + 1
        var high = boundaries.count - 1
        var best = startIdx
        while low <= high {
            let mid = (low + high) / 2
            let slice = nsLine.substring(with: NSRange(location: startOffset, length: boundaries[mid] - startOffset))
            if measureWidth(slice, font: font) <= maxWidth {
                best = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }

    private static func sliceTokens(_ tokens: [CodeHighlightToken], to segment: NSRange) -> [CodeHighlightToken] {
        let segStart = segment.location
        let segEnd = segment.upperBound
        var sliced: [CodeHighlightToken] = []
        for token in tokens {
            let tokStart = max(token.range.location, segStart)
            let tokEnd = min(token.range.upperBound, segEnd)
            if tokEnd > tokStart {
                sliced.append(CodeHighlightToken(
                    range: NSRange(location: tokStart - segStart, length: tokEnd - tokStart),
                    kind: token.kind
                ))
            }
        }
        return sliced
    }

    private static func computeComposedBoundaries(in nsLine: NSString) -> [Int] {
        var boundaries = [0]
        var offset = 0
        while offset < nsLine.length {
            let upper = nsLine.rangeOfComposedCharacterSequence(at: offset).upperBound
            let next = max(upper, offset + 1)
            boundaries.append(min(next, nsLine.length))
            offset = next
        }
        return boundaries
    }
}
