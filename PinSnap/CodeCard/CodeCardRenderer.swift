import CoreGraphics
import CoreImage
import CoreText
import Foundation

struct CodeCardRenderResult: Sendable {
    let image: CGImage
    let pointSize: CGSize
    let metrics: CodeCardMetrics
}

struct BlurRenderTarget {
    let pixelWidth: Int
    let pixelHeight: Int
    let scaleX: CGFloat
    let scaleY: CGFloat
    let colorSpace: CGColorSpace
    let fallbackColor: SRGBColor
}

private struct LineDrawContext {
    let metrics: CodeCardMetrics
    let style: CodeCardStyle
    let theme: CodeCardTheme
    let font: CTFont
    let baselineOffset: CGFloat
}

enum CodeCardRenderer {
    static let ciContext = CIContext()

    static func render(document: CodeCardDocument, scale: CGFloat? = nil) -> CodeCardRenderResult? {
        let metrics = CodeCardLayout.compute(document: document, requestedScale: scale)
        let renderScale = metrics.effectiveExportScale
        let pixelWidth = max(1, min(
            CodeCardLayout.maxExportPixelDimension,
            Int((metrics.canvasSize.width * renderScale).rounded())
        ))
        let pixelHeight = max(1, min(
            CodeCardLayout.maxExportPixelDimension,
            Int((metrics.canvasSize.height * renderScale).rounded())
        ))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = makeContext(width: pixelWidth, height: pixelHeight, colorSpace: colorSpace)
        else {
            return nil
        }

        let scaleX = CGFloat(pixelWidth) / metrics.canvasSize.width
        let scaleY = CGFloat(pixelHeight) / metrics.canvasSize.height
        context.scaleBy(x: scaleX, y: scaleY)

        let style = document.style
        let theme = style.theme
        let hasOuterClip = beginOuterClipIfNeeded(style: style, metrics: metrics, in: context)
        drawBackground(style, size: metrics.canvasSize, colorSpace: colorSpace, in: context)
        drawWindowShell(metrics: metrics, style: style, theme: theme, in: context)
        drawTitleBar(title: document.title, metrics: metrics, style: style, theme: theme, in: context)

        let contentTheme = style.windowChromeStyle.resolvedContentTheme(for: theme)
        let blurBands = drawLines(metrics: metrics, style: style, theme: contentTheme, in: context)
        if metrics.wasLineCountTruncated {
            drawTruncationFooter(metrics: metrics, theme: contentTheme, in: context)
        }
        if !blurBands.isEmpty {
            let target = BlurRenderTarget(
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                scaleX: scaleX,
                scaleY: scaleY,
                colorSpace: colorSpace,
                fallbackColor: style.windowChromeStyle.resolvedWindowBackground(for: theme)
            )
            applyGaussianBlur(bands: blurBands, in: context, target: target)
        }
        if hasOuterClip { context.restoreGState() }
        guard let finalImage = context.makeImage() else { return nil }
        return CodeCardRenderResult(image: finalImage, pointSize: metrics.canvasSize, metrics: metrics)
    }

    private static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )
    }

    private static func drawBackground(
        _ style: CodeCardStyle,
        size: CGSize,
        colorSpace: CGColorSpace,
        in context: CGContext
    ) {
        let fullRect = CGRect(origin: .zero, size: size)
        if style.backgroundStyle.isTransparent || style.padding <= 0.5 {
            context.clear(fullRect)
            return
        }
        switch style.backgroundStyle {
        case .transparent:
            context.clear(fullRect)
        case let .solid(hex):
            let color = ColorConversion.parseHex(hex)?.color ?? SRGBColor(red: 0.12, green: 0.16, blue: 0.23)
            context.setFillColor(color.cgColor)
            context.fill(fullRect)
        case let .gradient(preset):
            let colors = [preset.startColor.cgColor, preset.endColor.cgColor] as CFArray
            let locations: [CGFloat] = [0.0, 1.0]
            guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
                context.setFillColor(preset.startColor.cgColor)
                context.fill(fullRect)
                return
            }
            let radians = preset.angleDegrees * .pi / 180.0
            let dx = cos(radians)
            let dy = sin(radians)
            let halfDiag = hypot(size.width, size.height) * 0.5
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: center.x - dx * halfDiag, y: center.y - dy * halfDiag),
                end: CGPoint(x: center.x + dx * halfDiag, y: center.y + dy * halfDiag),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
    }

    private static func drawWindowShell(
        metrics: CodeCardMetrics,
        style: CodeCardStyle,
        theme: CodeCardTheme,
        in context: CGContext
    ) {
        let radius = clampedCornerRadius(style.cornerRadius, in: metrics.cardRect)
        let cardPath = CGPath(roundedRect: metrics.cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let windowBG = style.windowChromeStyle.resolvedWindowBackground(for: theme)

        if style.padding > 0.5 {
            let shadow = CodeCardLayout.shadowSpec(for: style)
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: shadow.offsetY),
                blur: shadow.blur,
                color: SRGBColor(red: 0, green: 0, blue: 0, alpha: shadow.strength).cgColor
            )
            context.addPath(cardPath)
            context.setFillColor(windowBG.cgColor)
            context.fillPath()
            context.restoreGState()
        }

        context.saveGState()
        context.addPath(cardPath)
        context.setFillColor(windowBG.cgColor)
        context.fillPath()
        context.restoreGState()

        drawWindowShellBorder(metrics: metrics, style: style, theme: theme, radius: radius, in: context)
    }

    private static func drawTitleBar(
        title: String,
        metrics: CodeCardMetrics,
        style: CodeCardStyle,
        theme: CodeCardTheme,
        in context: CGContext
    ) {
        let barRect = metrics.titleBarRect
        if style.showTrafficLights {
            drawTrafficLights(in: barRect, context: context)
        }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        let titleFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 12.5, nil)
        let titleColor = style.windowChromeStyle.resolvedTitleTextColor(for: theme).cgColor
        let leftInset: CGFloat = style.showTrafficLights ? 78 : 16
        let rightInset: CGFloat = 16
        let availableWidth = max(40, barRect.width - leftInset - rightInset)
        var ctLine = makeCTLine(trimmedTitle, font: titleFont, color: titleColor)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var width = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil))
        if width > availableWidth {
            let ellipsis = makeCTLine("…", font: titleFont, color: titleColor)
            if let truncated = CTLineCreateTruncatedLine(ctLine, Double(availableWidth), .middle, ellipsis) {
                ctLine = truncated
                width = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil))
            }
        }
        let clipRect = CGRect(
            x: barRect.minX + leftInset,
            y: barRect.minY,
            width: availableWidth,
            height: barRect.height
        )
        let drawX = max(clipRect.minX, barRect.midX - width * 0.5)
        let baselineY = barRect.midY - (ascent - descent) * 0.5
        context.saveGState()
        context.clip(to: clipRect)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: drawX, y: baselineY)
        CTLineDraw(ctLine, context)
        context.restoreGState()
    }

    private static func drawLines(
        metrics: CodeCardMetrics,
        style: CodeCardStyle,
        theme: CodeCardTheme,
        in context: CGContext
    ) -> [CGRect] {
        let codeFont = CodeCardFontCatalog.resolveCTFont(named: style.fontName, size: style.fontSize)
        let ascent = CTFontGetAscent(codeFont)
        let descent = CTFontGetDescent(codeFont)
        let baselineOffset = (metrics.lineHeight - (ascent + descent)) * 0.5 + descent
        let drawCtx = LineDrawContext(
            metrics: metrics,
            style: style,
            theme: theme,
            font: codeFont,
            baselineOffset: baselineOffset
        )
        let radius = clampedCornerRadius(style.cornerRadius, in: metrics.cardRect)
        let cardPath = CGPath(roundedRect: metrics.cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.addPath(cardPath)
        context.clip()
        defer { context.restoreGState() }

        var blurBands: [CGRect] = []
        for (visualIndex, visualLine) in metrics.visualLines.enumerated() {
            if let blurBand = drawSingleLine(visualLine, index: visualIndex, ctx: drawCtx, in: context) {
                blurBands.append(blurBand)
            }
        }
        return blurBands
    }

    private static func drawSingleLine(
        _ visualLine: CodeCardVisualLine,
        index: Int,
        ctx: LineDrawContext,
        in context: CGContext
    ) -> CGRect? {
        let lineTopY = ctx.metrics.codeAreaRect.maxY - CGFloat(index) * ctx.metrics.lineHeight
        let bandRect = CGRect(
            x: ctx.metrics.cardRect.minX,
            y: lineTopY - ctx.metrics.lineHeight,
            width: ctx.metrics.cardRect.width,
            height: ctx.metrics.lineHeight
        )
        drawLineBackdrop(visualLine, bandRect: bandRect, theme: ctx.theme, in: context)
        let baselineY = bandRect.minY + ctx.baselineOffset
        drawGutter(visualLine, bandRect: bandRect, baselineY: baselineY, ctx: ctx, in: context)
        drawCodeText(
            visualLine: visualLine,
            drawX: ctx.metrics.cardRect.minX + ctx.metrics.codeInsetX,
            baselineY: baselineY,
            ctx: ctx,
            in: context
        )
        guard visualLine.isBlurred else { return nil }
        let codeWidth = ctx.metrics.cardRect.width - ctx.metrics.codeInsetX - CodeCardLayout.cardHorizontalPadding + 4
        return CGRect(
            x: ctx.metrics.cardRect.minX + ctx.metrics.codeInsetX - 2,
            y: bandRect.minY,
            width: max(0, codeWidth),
            height: bandRect.height
        )
    }

    private static func drawGutter(
        _ visualLine: CodeCardVisualLine,
        bandRect: CGRect,
        baselineY: CGFloat,
        ctx: LineDrawContext,
        in context: CGContext
    ) {
        guard ctx.metrics.gutterWidth > 0, !visualLine.isContinuation else { return }
        if ctx.style.showLineNumbers {
            let numText = "\(visualLine.sourceLineIndex + 1)"
            let numColor = withAlpha(ctx.theme.lineNumber, multiplier: visualLine.opacity).cgColor
            let ctLine = makeCTLine(numText, font: ctx.font, color: numColor)
            let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: bandRect.minX + ctx.metrics.gutterWidth - 2 - width, y: baselineY)
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }
        if let diffKind = visualLine.diffKind {
            let symbol = diffKind == .added ? "+" : "-"
            let symColor = (diffKind == .added ? ctx.theme.diffAddedGutter : ctx.theme.diffRemovedGutter).cgColor
            let ctLine = makeCTLine(symbol, font: ctx.font, color: symColor)
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: bandRect.minX + 10, y: baselineY)
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }
    }

    private static func drawCodeText(
        visualLine: CodeCardVisualLine,
        drawX: CGFloat,
        baselineY: CGFloat,
        ctx: LineDrawContext,
        in context: CGContext
    ) {
        guard !visualLine.displayText.isEmpty else { return }
        let baseColor = withAlpha(ctx.theme.foreground, multiplier: visualLine.opacity).cgColor
        let attrString = NSMutableAttributedString(
            string: visualLine.displayText,
            attributes: [
                .init(kCTFontAttributeName as String): ctx.font,
                .init(kCTForegroundColorAttributeName as String): baseColor
            ]
        )
        let fullLength = attrString.length
        for token in visualLine.tokens {
            let start = max(0, min(token.range.location, fullLength))
            let end = max(start, min(token.range.upperBound, fullLength))
            guard end > start else { continue }
            let tokenColor = withAlpha(ctx.theme.color(for: token.kind), multiplier: visualLine.opacity).cgColor
            attrString.addAttribute(
                .init(kCTForegroundColorAttributeName as String),
                value: tokenColor,
                range: NSRange(location: start, length: end - start)
            )
        }
        let ctLine = CTLineCreateWithAttributedString(attrString)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: drawX, y: baselineY)
        CTLineDraw(ctLine, context)
        context.restoreGState()
    }
}
