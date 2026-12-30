import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct CodeCardExportAndChromeTests {
    @Test("Dark and light themes keep code text and background contrast high")
    func themeContrast() throws {
        var darkStyle = CodeCardStyle.default
        darkStyle.themeID = .xcodeDark
        darkStyle.showLineNumbers = false
        let darkRender = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(
                code: String(repeating: "let value = 12345 ", count: 6),
                language: .plainText,
                style: darkStyle
            ),
            scale: 2.0
        ))
        let darkRange = codeAreaBrightnessRange(darkRender.image, metrics: darkRender.metrics, scale: 2.0)
        #expect(darkRange.max > 650)

        var lightStyle = CodeCardStyle.default
        lightStyle.themeID = .xcodeLight
        lightStyle.showLineNumbers = false
        let lightRender = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(
                code: String(repeating: "let value = 12345 ", count: 6),
                language: .plainText,
                style: lightStyle
            ),
            scale: 2.0
        ))
        let lightRange = codeAreaBrightnessRange(lightRender.image, metrics: lightRender.metrics, scale: 2.0)
        #expect(lightRange.min < 150)
        #expect(lightRange.max > 650)
    }

    @Test("Forced dark/light window chrome uses matching code colors and keeps text/background contrast high")
    func forcedChromeUsesContrastingContentTheme() throws {
        var style = CodeCardStyle.default
        style.windowChromeStyle = .light
        style.themeID = .xcodeDark
        style.showLineNumbers = false
        let darkThemeLightChrome = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(
                code: String(repeating: "let value = 12345 ", count: 6),
                language: .plainText,
                style: style
            ),
            scale: 2.0
        ))
        let lightRange = codeAreaBrightnessRange(
            darkThemeLightChrome.image,
            metrics: darkThemeLightChrome.metrics,
            scale: 2.0
        )
        #expect(lightRange.min < 150, "Dark-theme text should render as dark text on a white window")
        #expect(lightRange.max > 650)

        style.windowChromeStyle = .dark
        style.themeID = .xcodeLight
        let lightThemeDarkChrome = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(
                code: String(repeating: "let value = 12345 ", count: 6),
                language: .plainText,
                style: style
            ),
            scale: 2.0
        ))
        let darkRange = codeAreaBrightnessRange(
            lightThemeDarkChrome.image,
            metrics: lightThemeDarkChrome.metrics,
            scale: 2.0
        )
        #expect(darkRange.max > 650, "Light-theme text should render as light text on a dark window")
        #expect(darkRange.min < 200)
    }

    @MainActor
    @Test("Preview canvas window chrome matches forced dark/light chrome resolution")
    func previewCanvasChromeMatchesForcedChrome() {
        let canvas = CodeCardCanvasView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        var style = CodeCardStyle.default
        style.themeID = .xcodeLight
        style.windowChromeStyle = .dark
        canvas.applyDocument(CodeCardDocument(code: "let a = 1", style: style))
        expectCanvasChrome(canvas, matches: style)

        style.themeID = .xcodeDark
        style.windowChromeStyle = .light
        canvas.updateStyle(style)
        expectCanvasChrome(canvas, matches: style)
    }

    @Test(
        "Very tall wrapped content keeps target scale and pixel caps at 2x/3x without dropping below 1x"
    )
    func tallWrappedCardsPreserveRequestedExportScale() throws {
        for exportScale in [CodeCardExportScale.twoX, CodeCardExportScale.threeX] {
            var style = CodeCardStyle.default
            style.widthMode = .compact
            style.fontSize = 24
            style.exportScale = exportScale
            let code = (0 ..< 200).map { _ in String(repeating: "abcde ", count: 40) }.joined(separator: "\n")
            let render = try #require(CodeCardRenderer.render(
                document: CodeCardDocument(code: code, style: style),
                scale: CGFloat(exportScale.rawValue)
            ))
            let scale = CGFloat(exportScale.rawValue)
            #expect(abs(render.metrics.effectiveExportScale - scale) < 0.001)
            #expect(render.image.width <= CodeCardLayout.maxExportPixelDimension)
            #expect(render.image.height <= CodeCardLayout.maxExportPixelDimension)
            #expect(render.image.height == Int((render.pointSize.height * scale).rounded()))
            if render.metrics.wasLineCountTruncated {
                #expect(render.metrics.renderedSourceLineCount < render.metrics.totalSourceLines)
            }
        }
    }

    @Test(
        "Transparent background with small padding reserves shadow expansion and leaves no clipped outer pixels"
    )
    func transparentShadowDoesNotClipAtCanvasEdge() throws {
        var style = CodeCardStyle.default
        style.backgroundStyle = .transparent
        style.padding = 16
        let render = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(code: "let x = 1", style: style),
            scale: 2.0
        ))
        let image = render.image
        let data = try #require(image.dataProvider?.data as Data?)
        let bytesPerRow = image.bytesPerRow
        func alphaAt(pixelX: Int, pixelY: Int) -> CGFloat {
            let offset = pixelY * bytesPerRow + pixelX * 4 + 3
            guard offset + 1 <= data.count else { return 1 }
            return CGFloat(data[offset]) / 255.0
        }
        var maxBorderAlpha: CGFloat = 0
        for col in 0 ..< image.width {
            maxBorderAlpha = max(
                maxBorderAlpha,
                alphaAt(pixelX: col, pixelY: 0),
                alphaAt(pixelX: col, pixelY: image.height - 1)
            )
        }
        for row in 0 ..< image.height {
            maxBorderAlpha = max(
                maxBorderAlpha,
                alphaAt(pixelX: 0, pixelY: row),
                alphaAt(pixelX: image.width - 1, pixelY: row)
            )
        }
        #expect(maxBorderAlpha < 0.02)
    }

    @MainActor
    private func expectCanvasChrome(_ canvas: CodeCardCanvasView, matches style: CodeCardStyle) {
        let expectedBackground = style.windowChromeStyle.resolvedWindowBackground(for: style.theme)
        let expectedTitle = style.windowChromeStyle.resolvedTitleTextColor(for: style.theme)
        #expect(sRGBHex(canvas.shellView.layer?.backgroundColor) == expectedBackground.hexString)
        #expect(sRGBHex(canvas.titleField.textColor) == expectedTitle.hexString)
    }

    private func sRGBHex(_ color: NSColor?) -> String? {
        guard let converted = color?.usingColorSpace(.sRGB) else { return nil }
        return SRGBColor(
            red: converted.redComponent,
            green: converted.greenComponent,
            blue: converted.blueComponent,
            alpha: converted.alphaComponent
        ).hexString
    }

    private func sRGBHex(_ color: CGColor?) -> String? {
        guard let color, let nsColor = NSColor(cgColor: color) else { return nil }
        return sRGBHex(nsColor)
    }

    private func codeAreaBrightnessRange(
        _ image: CGImage,
        metrics: CodeCardMetrics,
        scale: CGFloat
    ) -> (min: Int, max: Int) {
        guard let data = image.dataProvider?.data as Data? else { return (0, 0) }
        let leftPx = max(0, Int(((metrics.cardRect.minX + metrics.codeInsetX) * scale).rounded()))
        let rightPx = min(image.width, Int(((metrics.cardRect.maxX - 24) * scale).rounded()))
        let topPx = max(0, image.height - Int((metrics.codeAreaRect.maxY * scale).rounded()))
        let bottomPx = min(image.height, image.height - Int((metrics.codeAreaRect.minY * scale).rounded()))
        guard leftPx < rightPx, topPx < bottomPx else { return (0, 0) }
        var minSum = Int.max
        var maxSum = 0
        for rowIndex in topPx ..< bottomPx {
            let rowStart = rowIndex * image.bytesPerRow
            for colIndex in stride(from: leftPx, to: rightPx, by: 2) {
                let offset = rowStart + colIndex * 4
                guard offset + 2 < data.count else { continue }
                let sum = Int(data[offset]) + Int(data[offset + 1]) + Int(data[offset + 2])
                minSum = min(minSum, sum)
                maxSum = max(maxSum, sum)
            }
        }
        return (minSum == Int.max ? 0 : minSum, maxSum)
    }
}
