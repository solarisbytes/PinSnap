import CoreGraphics
import CoreImage
import CoreText
import Foundation

extension CodeCardRenderer {
    static func clampedCornerRadius(_ rawRadius: CGFloat, in rect: CGRect) -> CGFloat {
        let safeRadius = CodeCardStyle.clampedCornerRadius(rawRadius)
        let maxRadius = max(0, min(rect.width, rect.height) * 0.5)
        return min(safeRadius, maxRadius)
    }

    static func beginOuterClipIfNeeded(
        style: CodeCardStyle,
        metrics: CodeCardMetrics,
        in context: CGContext
    ) -> Bool {
        guard !style.backgroundStyle.isTransparent, style.padding > 0.5 else { return false }
        let fullRect = CGRect(origin: .zero, size: metrics.canvasSize)
        context.clear(fullRect)
        let outerRadius = clampedCornerRadius(style.cornerRadius, in: fullRect)
        let outerPath = CGPath(
            roundedRect: fullRect,
            cornerWidth: outerRadius,
            cornerHeight: outerRadius,
            transform: nil
        )
        context.saveGState()
        context.addPath(outerPath)
        context.clip()
        return true
    }

    static func drawWindowShellBorder(
        metrics: CodeCardMetrics,
        style: CodeCardStyle,
        theme: CodeCardTheme,
        radius: CGFloat,
        in context: CGContext
    ) {
        let borderRect = style.padding <= 0.5 ? metrics.cardRect.insetBy(dx: 0.5, dy: 0.5) : metrics.cardRect
        guard borderRect.width > 0, borderRect.height > 0 else { return }
        let borderRadius = style.padding <= 0.5 ? max(0, radius - 0.5) : radius
        context.saveGState()
        let borderPath = CGPath(
            roundedRect: borderRect,
            cornerWidth: borderRadius,
            cornerHeight: borderRadius,
            transform: nil
        )
        context.addPath(borderPath)
        context.setStrokeColor(style.windowChromeStyle.resolvedBorderColor(for: theme).cgColor)
        context.setLineWidth(1.0)
        context.strokePath()
        context.restoreGState()
    }

    static func drawTrafficLights(in barRect: CGRect, context: CGContext) {
        let dotColors = ["#FF5F56", "#FFBD2E", "#27C93F"]
        let diameter: CGFloat = 12
        let spacing: CGFloat = 8
        let startX = barRect.minX + 16
        let dotY = barRect.midY - diameter * 0.5
        for (index, hex) in dotColors.enumerated() {
            let color = ColorConversion.parseHex(hex)?.color ?? .red
            let dotRect = CGRect(
                x: startX + CGFloat(index) * (diameter + spacing),
                y: dotY,
                width: diameter,
                height: diameter
            )
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: dotRect)
        }
    }

    static func drawLineBackdrop(
        _ visualLine: CodeCardVisualLine,
        bandRect: CGRect,
        theme: CodeCardTheme,
        in context: CGContext
    ) {
        let barRect = CGRect(x: bandRect.minX, y: bandRect.minY, width: 3, height: bandRect.height)
        if let diffKind = visualLine.diffKind {
            let fill = diffKind == .added ? theme.diffAddedFill : theme.diffRemovedFill
            let accent = diffKind == .added ? theme.diffAddedGutter : theme.diffRemovedGutter
            context.setFillColor(fill.cgColor)
            context.fill(bandRect)
            context.setFillColor(accent.cgColor)
            context.fill(barRect)
        } else if visualLine.isHighlighted {
            context.setFillColor(theme.highlightLineFill.cgColor)
            context.fill(bandRect)
            context.setFillColor(theme.highlightAccentBar.cgColor)
            context.fill(barRect)
        }
    }

    static func drawTruncationFooter(metrics: CodeCardMetrics, theme: CodeCardTheme, in context: CGContext) {
        let text = L10n.format(
            "codeCard.truncated",
            metrics.renderedSourceLineCount,
            metrics.totalSourceLines
        )
        let font = CTFontCreateWithName("HelveticaNeue" as CFString, 11, nil)
        let ctLine = makeCTLine(text, font: font, color: theme.lineNumber.cgColor)
        let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
        let drawX = metrics.cardRect.midX - width * 0.5
        let drawY = metrics.cardRect.minY + 10
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(ctLine, context)
        context.restoreGState()
    }

    static func applyGaussianBlur(
        bands: [CGRect],
        in context: CGContext,
        target: BlurRenderTarget
    ) {
        guard let snapshot = context.makeImage() else { return }
        let radius = max(5.0, 7.0 * ((target.scaleX + target.scaleY) * 0.5))
        for band in bands {
            let leftPx = max(0, min(target.pixelWidth, Int((band.minX * target.scaleX).rounded(.up))))
            let rightPx = max(leftPx, min(target.pixelWidth, Int((band.maxX * target.scaleX).rounded(.down))))
            let topPx = max(
                0,
                min(target.pixelHeight, target.pixelHeight - Int((band.maxY * target.scaleY).rounded(.down)))
            )
            let bottomPx = max(
                topPx,
                min(target.pixelHeight, target.pixelHeight - Int((band.minY * target.scaleY).rounded(.up)))
            )
            let cropW = rightPx - leftPx
            let cropH = bottomPx - topPx
            guard cropW > 1, cropH > 1 else {
                context.saveGState()
                context.setAlpha(1.0)
                context.setFillColor(withAlpha(target.fallbackColor, multiplier: 1.0).cgColor)
                context.fill(band)
                context.restoreGState()
                continue
            }

            let pixelCrop = CGRect(x: leftPx, y: topPx, width: cropW, height: cropH)
            let drawTarget = CGRect(
                x: CGFloat(leftPx) / target.scaleX,
                y: CGFloat(target.pixelHeight - bottomPx) / target.scaleY,
                width: CGFloat(cropW) / target.scaleX,
                height: CGFloat(cropH) / target.scaleY
            )
            context.saveGState()
            context.setAlpha(1.0)
            context.clip(to: drawTarget)
            if let blurred = makeBlurredPatch(
                from: snapshot,
                pixelCrop: pixelCrop,
                radius: radius,
                colorSpace: target.colorSpace
            ) {
                context.interpolationQuality = .none
                context.draw(blurred, in: drawTarget)
            } else {
                context.setFillColor(withAlpha(target.fallbackColor, multiplier: 1.0).cgColor)
                context.fill(drawTarget)
            }
            context.restoreGState()
        }
    }

    private static func makeBlurredPatch(
        from image: CGImage,
        pixelCrop: CGRect,
        radius: CGFloat,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        guard let patch = image.cropping(to: pixelCrop) else { return nil }
        let ciImage = CIImage(cgImage: patch)
        let extent = ciImage.extent
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent) else { return nil }
        return ciContext.createCGImage(output, from: extent, format: .RGBA8, colorSpace: colorSpace)
    }

    static func makeCTLine(_ text: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        guard let attr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary) else {
            return CTLineCreateWithAttributedString(NSAttributedString(string: text))
        }
        return CTLineCreateWithAttributedString(attr)
    }

    static func withAlpha(_ color: SRGBColor, multiplier: CGFloat) -> SRGBColor {
        SRGBColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha * multiplier)
    }
}
