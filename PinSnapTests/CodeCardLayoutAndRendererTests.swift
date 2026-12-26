import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct CodeCardLayoutAndRendererTests {
    @Test("Tab expansion aligns to columns and limits max expanded characters per line")
    func tabExpansionAndCharCap() {
        #expect(CodeCardLayout.expandTabs(in: "\tlet val = 1", tabWidth: 4) == "    let val = 1")
        #expect(CodeCardLayout.expandTabs(in: "a\tb", tabWidth: 4) == "a   b")
        #expect(CodeCardLayout.expandTabs(in: "a\tb", tabWidth: 2) == "a b")
        let hugeLine = String(repeating: "x", count: 800)
        #expect(CodeCardLayout.expandTabs(in: hugeLine, tabWidth: 4).count == CodeCardLayout.maxExpandedCharsPerLine)
    }

    @Test(
        "Soft-wrapped continuations omit line numbers, empty text renders safely, over 200 lines truncate"
    )
    func wrappingTruncationAndPixelClamping() {
        let longCode = String(repeating: "let longIdentifier = 123456; ", count: 12)
        var style = CodeCardStyle.default
        style.widthMode = .compact
        let doc = CodeCardDocument(code: longCode, title: "long.swift", language: .swift, style: style)
        let metrics = CodeCardLayout.compute(document: doc)
        #expect(metrics.visualLines.count > 1)
        #expect(metrics.visualLines[0].isContinuation == false)
        #expect(metrics.visualLines[1].isContinuation == true)

        let emptyDoc = CodeCardDocument(code: "", title: "", language: .auto, style: .default)
        let emptyMetrics = CodeCardLayout.compute(document: emptyDoc)
        #expect(emptyMetrics.visualLines.count == 1)

        let manyLines = (0 ..< 250).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        let truncatedMetrics = CodeCardLayout.compute(document: CodeCardDocument(code: manyLines))
        #expect(truncatedMetrics.wasLineCountTruncated)
        #expect(truncatedMetrics.totalSourceLines == 250)
        #expect(truncatedMetrics.renderedSourceLineCount <= CodeCardLayout.maxRenderLines)
        #expect(truncatedMetrics.renderedSourceLineCount >= 1)
        #expect(truncatedMetrics.visualLines.count <= CodeCardLayout.maxVisualLines)

        let clampedScale = CodeCardLayout.clampExportScale(
            requested: 3.0,
            canvasSize: CGSize(width: 4000, height: 4000)
        )
        #expect(clampedScale * 4000 <= CGFloat(CodeCardLayout.maxExportPixelDimension) + 0.01)
        #expect(clampedScale >= 1.0)
    }

    @Test(
        "Offline 2x/3x sizes are exact, transparent background keeps alpha, and dark/light backgrounds differ"
    )
    func renderScalesTransparencyAndThemes() throws {
        var darkStyle = CodeCardStyle.default
        darkStyle.themeID = .xcodeDark
        darkStyle.backgroundStyle = .transparent
        darkStyle.padding = 0
        let darkDoc = CodeCardDocument(code: "let value = 42", title: "a.swift", language: .swift, style: darkStyle)

        let twoX = try #require(CodeCardRenderer.render(document: darkDoc, scale: 2.0))
        let threeX = try #require(CodeCardRenderer.render(document: darkDoc, scale: 3.0))
        #expect(twoX.metrics.hasBakedShadow == false)
        #expect(twoX.image.width == Int((twoX.pointSize.width * 2.0).rounded()))
        #expect(twoX.image.height == Int((twoX.pointSize.height * 2.0).rounded()))
        #expect(threeX.image.width == Int((threeX.pointSize.width * 3.0).rounded()))
        #expect(threeX.image.height == Int((threeX.pointSize.height * 3.0).rounded()))

        // With transparent background and no padding, the area outside rounded corners should be fully transparent
        let cornerPixel = try #require(ColorConversion.sRGBPixelColor(in: twoX.image, x: 0, y: 0))
        #expect(cornerPixel.alpha < 0.01)

        var paddedDark = darkStyle
        paddedDark.padding = 32
        paddedDark.backgroundStyle = .gradient(.hyper)
        let paddedRender = try #require(
            CodeCardRenderer.render(document: CodeCardDocument(code: "let a = 1", style: paddedDark), scale: 2.0)
        )
        #expect(paddedRender.metrics.hasBakedShadow == false)
        let darkCenter = try #require(ColorConversion.sRGBPixelColor(
            in: paddedRender.image,
            x: paddedRender.image.width / 2,
            y: paddedRender.image.height / 2
        ))

        var lightStyle = paddedDark
        lightStyle.themeID = .xcodeLight
        let lightRender = try #require(
            CodeCardRenderer.render(document: CodeCardDocument(code: "let a = 1", style: lightStyle), scale: 2.0)
        )
        let lightCenter = try #require(ColorConversion.sRGBPixelColor(
            in: lightRender.image,
            x: lightRender.image.width / 2,
            y: lightRender.image.height / 2
        ))
        #expect(lightCenter.relativeLuminance > darkCenter.relativeLuminance + 0.5)
    }

    @Test("Code card outer corner radius clips cleanly with zero corner bleed and accurate hasBakedShadow")
    func cornerRadiusAndBakedShadowSemantics() throws {
        var padded = CodeCardStyle.default
        padded.padding = 32
        padded.backgroundStyle = .gradient(.hyper)
        padded.cornerRadius = 12
        let paddedRender = try #require(
            CodeCardRenderer.render(document: CodeCardDocument(code: "let a = 1", style: padded), scale: 2.0)
        )
        #expect(paddedRender.metrics.hasBakedShadow == false)
        let paddedCorner = try #require(ColorConversion.sRGBPixelColor(in: paddedRender.image, x: 0, y: 0))
        #expect(paddedCorner.alpha < 0.01)

        var sharp = padded
        sharp.cornerRadius = 0
        let sharpRender = try #require(
            CodeCardRenderer.render(document: CodeCardDocument(code: "let a = 1", style: sharp), scale: 2.0)
        )
        let sharpCorner = try #require(ColorConversion.sRGBPixelColor(in: sharpRender.image, x: 0, y: 0))
        #expect(sharpCorner.alpha > 0.99)

        var zeroPadGradient = padded
        zeroPadGradient.padding = 0
        let zeroPadRender = try #require(
            CodeCardRenderer.render(document: CodeCardDocument(code: "let a = 1", style: zeroPadGradient), scale: 2.0)
        )
        #expect(zeroPadRender.metrics.hasBakedShadow == false)
        let zeroPadCorner = try #require(ColorConversion.sRGBPixelColor(in: zeroPadRender.image, x: 0, y: 0))
        #expect(zeroPadCorner.alpha < 0.01)

        var transparentPadded = padded
        transparentPadded.backgroundStyle = .transparent
        let transparentRender = try #require(
            CodeCardRenderer.render(
                document: CodeCardDocument(code: "let a = 1", style: transparentPadded),
                scale: 2.0
            )
        )
        #expect(transparentRender.metrics.hasBakedShadow == true)
        #expect(transparentRender.metrics.hasBakedCornerRadius == true)
        let transparentCorner = try #require(ColorConversion.sRGBPixelColor(in: transparentRender.image, x: 0, y: 0))
        #expect(transparentCorner.alpha < 0.01)
        #expect(paddedRender.metrics.hasBakedCornerRadius == true)
        #expect(sharpRender.metrics.hasBakedCornerRadius == false)
    }

    @Test("Code card edge cases: solid padded clip, transparent sharp zero-pad, blur clip, sub-threshold padding")
    func codeCardCornerAndPaddingEdgeCases() throws {
        var solidPadded = CodeCardStyle.default
        solidPadded.backgroundStyle = .solid(hex: "#0F172A")
        solidPadded.padding = 24
        solidPadded.cornerRadius = 12
        let solidRender = try #require(
            CodeCardRenderer.render(document: CodeCardDocument(code: "let a = 1", style: solidPadded), scale: 2.0)
        )
        let solidCorner = try #require(ColorConversion.sRGBPixelColor(in: solidRender.image, x: 0, y: 0))
        #expect(solidCorner.alpha < 0.01)

        var transparentSharp = solidPadded
        transparentSharp.backgroundStyle = .transparent
        transparentSharp.padding = 0
        transparentSharp.cornerRadius = 0
        let sharpRender = try #require(
            CodeCardRenderer.render(document: CodeCardDocument(code: "let a = 1", style: transparentSharp), scale: 2.0)
        )
        let sharpCorner = try #require(ColorConversion.sRGBPixelColor(in: sharpRender.image, x: 0, y: 0))
        #expect(sharpCorner.alpha > 0.99)
        #expect(sharpRender.metrics.hasBakedCornerRadius == false)

        var blurredAnnotations = CodeLineAnnotations()
        blurredAnnotations.blurredLines = [0]
        let blurredRender = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(code: "let secret = 1", style: solidPadded, annotations: blurredAnnotations),
            scale: 2.0
        ))
        let blurredCorner = try #require(ColorConversion.sRGBPixelColor(in: blurredRender.image, x: 0, y: 0))
        #expect(blurredCorner.alpha < 0.01)

        var tinyPad = solidPadded
        tinyPad.padding = 0.25
        #expect(CodeCardLayout.canvasOuterMargin(for: tinyPad) == 0)
    }

    @Test("Phase 2 Gaussian blur actually changes target row pixels with zero spill into adjacent rows")
    func gaussianBlurModifiesTargetLineWithoutBleed() throws {
        let code = [
            "let publicFirst = \"VISIBLE_ROW_ONE\"",
            "let secretToken = \"SK_TEST_ONLY_999999\"",
            "let publicThird = \"VISIBLE_ROW_THREE\""
        ].joined(separator: "\n")

        var style = CodeCardStyle.default
        style.backgroundStyle = .solid(hex: "#0F172A")
        style.padding = 24
        style.fontSize = 14
        style.showLineNumbers = true
        style.widthMode = .medium

        let cleanDoc = CodeCardDocument(code: code, title: "secret.swift", language: .swift, style: style)
        var blurredAnnotations = CodeLineAnnotations()
        blurredAnnotations.blurredLines = [1]
        let blurredDoc = CodeCardDocument(
            code: code,
            title: "secret.swift",
            language: .swift,
            style: style,
            annotations: blurredAnnotations
        )

        let clean = try #require(CodeCardRenderer.render(document: cleanDoc, scale: 2.0))
        let blurred = try #require(CodeCardRenderer.render(document: blurredDoc, scale: 2.0))
        #expect(clean.image.width == blurred.image.width)
        #expect(clean.image.height == blurred.image.height)

        let scale: CGFloat = 2.0
        let metrics = clean.metrics
        let row0Diff = maxChannelDiff(clean.image, blurred.image, lineIndex: 0, metrics: metrics, scale: scale)
        let row1Diff = maxChannelDiff(clean.image, blurred.image, lineIndex: 1, metrics: metrics, scale: scale)
        let row2Diff = maxChannelDiff(clean.image, blurred.image, lineIndex: 2, metrics: metrics, scale: scale)

        #expect(row1Diff > 40, "Blurred row pixels must change significantly")
        #expect(row0Diff == 0, "The row above must not be polluted by blur spill")
        #expect(row2Diff == 0, "The row below must not be polluted by blur spill")
    }

    @Test("Highlight focus, dimming others, and hiding Git diff leading markers measure correctly")
    func highlightDimAndDiffHideMarkers() {
        let code = [
            " let context = 1",
            "-let oldValue = 2",
            "+let newValue = 3"
        ].joined(separator: "\n")
        var annotations = CodeLineAnnotations()
        annotations.highlightedLines = [2]
        annotations.dimUnfocusedLines = true
        annotations.diffRemovedLines = [1]
        annotations.diffAddedLines = [2]
        annotations.hideDiffMarkers = true

        let doc = CodeCardDocument(code: code, title: "diff.swift", language: .swift, annotations: annotations)
        let metrics = CodeCardLayout.compute(document: doc)
        #expect(metrics.visualLines[0].opacity < 1.0)
        #expect(metrics.visualLines[2].opacity == 1.0)
        #expect(metrics.visualLines[1].diffKind == .removed)
        #expect(metrics.visualLines[2].diffKind == .added)
        #expect(!metrics.visualLines[1].displayText.hasPrefix("-"))
        #expect(!metrics.visualLines[2].displayText.hasPrefix("+"))
    }

    @Test("C1: Emoji, flags, ZWJ, and combining characters wrap safely at soft-wrap boundaries without infinite loops")
    func multiUTF16GraphemeSoftWrapTerminates() {
        var style = CodeCardStyle.default
        style.widthMode = .compact
        for emoji in ["😀", "🇨🇳", "👨‍👩‍👧‍👦", "e\u{0301}"] {
            for prefixCount in stride(from: 42, through: 58, by: 2) {
                let code = String(repeating: "a", count: prefixCount) + emoji + String(repeating: "b", count: 40)
                let metrics = CodeCardLayout.compute(document: CodeCardDocument(code: code, style: style))
                #expect(metrics.visualLines.count >= 2)
                #expect(metrics.visualLines.map(\.displayText).joined() == code)
            }
        }
    }

    @Test(
        "H7/H8/M1/L1: Very tall wrapped content scales proportionally, long titles fit, and 2x/3x pin sizes match"
    )
    func isotropicClampTitleClipAndPinPointSize() throws {
        var style = CodeCardStyle.default
        style.widthMode = .compact
        style.fontSize = 24
        let longCode = (0 ..< 200).map { _ in String(repeating: "abcde ", count: 40) }.joined(separator: "\n")
        let hugeRender = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(code: longCode, style: style),
            scale: 2.0
        ))
        #expect(hugeRender.image.width <= CodeCardLayout.maxExportPixelDimension)
        #expect(hugeRender.image.height <= CodeCardLayout.maxExportPixelDimension)
        let ratioX = CGFloat(hugeRender.image.width) / hugeRender.pointSize.width
        let ratioY = CGFloat(hugeRender.image.height) / hugeRender.pointSize.height
        #expect(abs(ratioX - ratioY) < 0.05)

        var titleStyle = CodeCardStyle.default
        titleStyle.backgroundStyle = .transparent
        titleStyle.padding = 48
        let longTitle = String(repeating: "very_long_filename_segment_", count: 6) + ".swift"
        let titleRender = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(code: "x", title: longTitle, style: titleStyle),
            scale: 2.0
        ))
        let noTitleRender = try #require(CodeCardRenderer.render(
            document: CodeCardDocument(code: "x", title: "", style: titleStyle),
            scale: 2.0
        ))
        let outerX = Int(((titleRender.metrics.cardRect.maxX + 4) * 2.0).rounded())
        let midY = titleRender.image.height - Int((titleRender.metrics.titleBarRect.midY * 2.0).rounded())
        let withTitlePixel = try #require(ColorConversion.sRGBPixelColor(in: titleRender.image, x: outerX, y: midY))
        let noTitlePixel = try #require(ColorConversion.sRGBPixelColor(in: noTitleRender.image, x: outerX, y: midY))
        #expect(withTitlePixel == noTitlePixel)

        let screenFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let size2x = PinGeometry.initialImagePointSize(
            pixelSize: titleRender.pointSize,
            screenScale: 1.0,
            visibleFrame: screenFrame
        )
        #expect(abs(size2x.width - titleRender.pointSize.width) < 0.5)
        #expect(abs(size2x.height - titleRender.pointSize.height) < 0.5)
    }

    private func maxChannelDiff(
        _ lhs: CGImage,
        _ rhs: CGImage,
        lineIndex: Int,
        metrics: CodeCardMetrics,
        scale: CGFloat
    ) -> Int {
        guard let lhsData = lhs.dataProvider?.data as Data?,
              let rhsData = rhs.dataProvider?.data as Data? else { return -1 }
        let lineTopY = metrics.codeAreaRect.maxY - CGFloat(lineIndex) * metrics.lineHeight
        let lineBottomY = lineTopY - metrics.lineHeight
        let topPx = max(0, lhs.height - Int((lineTopY * scale).rounded(.down)))
        let bottomPx = min(lhs.height, lhs.height - Int((lineBottomY * scale).rounded(.up)))
        let bytesPerPixel = 4
        var maxDiff = 0
        for row in topPx ..< bottomPx {
            let rowOffset = row * lhs.bytesPerRow
            for col in 0 ..< lhs.width {
                let offset = rowOffset + col * bytesPerPixel
                guard offset + 3 < lhsData.count, offset + 3 < rhsData.count else { continue }
                for channel in 0 ..< 4 {
                    let delta = abs(Int(lhsData[offset + channel]) - Int(rhsData[offset + channel]))
                    if delta > maxDiff { maxDiff = delta }
                }
            }
        }
        return maxDiff
    }
}
