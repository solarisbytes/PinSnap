import AppKit
import CoreGraphics

/// Pure geometry for color-picker sampling: supports Retina physical-pixel offset nudging and boundary clamping
/// (avoiding accumulated overshoot).
enum MagnifierSampling {
    struct SampleResult: Equatable, Sendable {
        let pixelX: Int
        let pixelY: Int
        let effectiveOffsetX: Int
        let effectiveOffsetY: Int
        let localPoint: CGPoint
    }

    static func resolveSample(
        cursorLocalPoint: CGPoint,
        offsetX: Int,
        offsetY: Int,
        screenSize: CGSize,
        imagePixelSize: CGSize
    ) -> SampleResult {
        let width = max(Int(imagePixelSize.width.rounded(.down)), 1)
        let height = max(Int(imagePixelSize.height.rounded(.down)), 1)
        guard screenSize.width > 0, screenSize.height > 0 else {
            return SampleResult(pixelX: 0, pixelY: 0, effectiveOffsetX: 0, effectiveOffsetY: 0, localPoint: .zero)
        }
        let scaleX = imagePixelSize.width / screenSize.width
        let scaleY = imagePixelSize.height / screenSize.height

        let rawX = Int((cursorLocalPoint.x * scaleX).rounded(.down))
        let topOffsetY = screenSize.height - cursorLocalPoint.y
        let rawY = Int((topOffsetY * scaleY).rounded(.down))

        let sampleX = min(max(rawX + offsetX, 0), width - 1)
        let sampleY = min(max(rawY + offsetY, 0), height - 1)
        let effectiveOffsetX = sampleX - rawX
        let effectiveOffsetY = sampleY - rawY

        let localX = (CGFloat(sampleX) + 0.5) / max(scaleX, 0.0001)
        let localY = screenSize.height - (CGFloat(sampleY) + 0.5) / max(scaleY, 0.0001)
        return SampleResult(
            pixelX: sampleX,
            pixelY: sampleY,
            effectiveOffsetX: effectiveOffsetX,
            effectiveOffsetY: effectiveOffsetY,
            localPoint: CGPoint(x: localX, y: localY)
        )
    }
}

/// Color-picker magnifier view: nearest-neighbor sampling shows local pixel cells, crosshair, multi-format color
/// values, and virtual nudge hints.
/// Ignores mouse events, does not steal focus, and flips to the other side of the cursor near screen edges.
@MainActor
final class MagnifierView: NSView {
    private let defaultSourceImage: CGImage
    private let defaultScreenSize: CGSize
    private var activeSourceImage: CGImage
    private let sampleRadius = 6 // 13×13 pixel grid

    private(set) var currentColor: SRGBColor = .black
    private(set) var samplePixelX = 0
    private(set) var samplePixelY = 0
    var colorFormat: ColorFormat = .hexUpper {
        didSet { needsDisplay = true }
    }

    var canNudgePixel = true {
        didSet { needsDisplay = true }
    }

    var currentFormattedColor: String {
        currentColor.formatted(as: colorFormat)
    }

    static let primaryReadoutFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)

    var readoutHintText: String {
        canNudgePixel ? L10n.tr("magnifier.hint.withNudge") : L10n.tr("magnifier.hint.plain")
    }

    static let panelSize = CGSize(width: 176, height: 214)

    init(image: CGImage, screenSize: CGSize) {
        defaultSourceImage = image
        defaultScreenSize = screenSize
        activeSourceImage = image
        super.init(frame: CGRect(origin: .zero, size: Self.panelSize))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.35).cgColor
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    func update(forLocalPoint point: CGPoint, in containerBounds: CGRect) {
        _ = update(forLocalPoint: point, pixelOffset: (0, 0), sourceOverride: nil, in: containerBounds)
    }

    @discardableResult
    func update(
        forLocalPoint point: CGPoint,
        pixelOffset: (x: Int, y: Int),
        sourceOverride: (image: CGImage, originRect: CGRect)? = nil,
        in containerBounds: CGRect
    ) -> (offsetX: Int, offsetY: Int) {
        let targetImage = sourceOverride?.image ?? defaultSourceImage
        let targetRect = sourceOverride?.originRect ?? CGRect(origin: .zero, size: defaultScreenSize)
        guard targetRect.width > 0, targetRect.height > 0 else { return (0, 0) }
        activeSourceImage = targetImage

        let relativeCursor = CGPoint(x: point.x - targetRect.minX, y: point.y - targetRect.minY)
        let sample = MagnifierSampling.resolveSample(
            cursorLocalPoint: relativeCursor,
            offsetX: pixelOffset.x,
            offsetY: pixelOffset.y,
            screenSize: targetRect.size,
            imagePixelSize: CGSize(width: targetImage.width, height: targetImage.height)
        )
        samplePixelX = sample.pixelX
        samplePixelY = sample.pixelY

        if let color = ColorConversion.sRGBPixelColor(in: targetImage, x: samplePixelX, y: samplePixelY) {
            currentColor = color
        }

        let anchor = CGPoint(x: targetRect.minX + sample.localPoint.x, y: targetRect.minY + sample.localPoint.y)
        frame = Self.preferredFrame(near: anchor, in: containerBounds)
        isHidden = false
        needsDisplay = true
        return (sample.effectiveOffsetX, sample.effectiveOffsetY)
    }

    /// Flips to the other side of the cursor near the right/bottom edge.
    static func preferredFrame(near cursor: CGPoint, in bounds: CGRect, offset: CGFloat = 18) -> CGRect {
        let size = panelSize
        var originX = cursor.x + offset
        var originY = cursor.y - offset - size.height

        if originX + size.width > bounds.maxX - 4 {
            originX = cursor.x - offset - size.width
        }
        if originY < bounds.minY + 4 {
            originY = cursor.y + offset
        }

        originX = min(max(originX, bounds.minX + 4), max(bounds.minX + 4, bounds.maxX - size.width - 4))
        originY = min(max(originY, bounds.minY + 4), max(bounds.minY + 4, bounds.maxY - size.height - 4))
        return CGRect(origin: CGPoint(x: originX, y: originY), size: size)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        NSColor(white: 0.12, alpha: 0.94).setFill()
        NSBezierPath(rect: bounds).fill()

        let infoHeight: CGFloat = 74
        let previewRect = CGRect(x: 0, y: infoHeight, width: bounds.width, height: bounds.height - infoHeight)
        drawPixelGrid(in: previewRect, context: context)
        drawColorReadout()
    }

    private func drawPixelGrid(in previewRect: CGRect, context: CGContext) {
        let gridCount = sampleRadius * 2 + 1
        let srcRect = CGRect(
            x: samplePixelX - sampleRadius,
            y: samplePixelY - sampleRadius,
            width: gridCount,
            height: gridCount
        )
        let imageBounds = CGRect(x: 0, y: 0, width: activeSourceImage.width, height: activeSourceImage.height)
        let validRect = srcRect.intersection(imageBounds)

        context.saveGState()
        context.clip(to: previewRect)
        context.interpolationQuality = .none

        NSColor.black.setFill()
        NSBezierPath(rect: previewRect).fill()

        let cellW = previewRect.width / CGFloat(gridCount)
        let cellH = previewRect.height / CGFloat(gridCount)
        let hasPatch = !validRect.isNull && validRect.width >= 1 && validRect.height >= 1
        if hasPatch, let patch = activeSourceImage.cropping(to: validRect) {
            let destX = previewRect.minX + (validRect.minX - srcRect.minX) * cellW
            let destY = previewRect.maxY - (validRect.maxY - srcRect.minY) * cellH
            context.draw(patch, in: CGRect(
                x: destX,
                y: destY,
                width: validRect.width * cellW,
                height: validRect.height * cellH
            ))
        }
        drawCrosshair(in: previewRect, cellSize: CGSize(width: cellW, height: cellH))
        context.restoreGState()
    }

    private func drawCrosshair(in previewRect: CGRect, cellSize: CGSize) {
        let centerRect = CGRect(
            x: previewRect.minX + CGFloat(sampleRadius) * cellSize.width,
            y: previewRect.minY + CGFloat(sampleRadius) * cellSize.height,
            width: cellSize.width,
            height: cellSize.height
        )
        NSColor.white.setStroke()
        let centerBox = NSBezierPath(rect: centerRect)
        centerBox.lineWidth = 1.5
        centerBox.stroke()

        let cross = NSBezierPath()
        cross.move(to: CGPoint(x: previewRect.minX, y: centerRect.midY))
        cross.line(to: CGPoint(x: centerRect.minX, y: centerRect.midY))
        cross.move(to: CGPoint(x: centerRect.maxX, y: centerRect.midY))
        cross.line(to: CGPoint(x: previewRect.maxX, y: centerRect.midY))
        cross.move(to: CGPoint(x: centerRect.midX, y: previewRect.minY))
        cross.line(to: CGPoint(x: centerRect.midX, y: centerRect.minY))
        cross.move(to: CGPoint(x: centerRect.midX, y: centerRect.maxY))
        cross.line(to: CGPoint(x: centerRect.midX, y: previewRect.maxY))
        NSColor(white: 1, alpha: 0.45).setStroke()
        cross.lineWidth = 1
        cross.stroke()
    }

    private func drawColorReadout() {
        let swatchRect = CGRect(x: 8, y: 45, width: 16, height: 16)
        let swatchPath = NSBezierPath(roundedRect: swatchRect, xRadius: 3, yRadius: 3)
        currentColor.nsColor.setFill()
        swatchPath.fill()
        NSColor(white: 1, alpha: 0.45).setStroke()
        swatchPath.lineWidth = 1
        swatchPath.stroke()

        let badgeRect = CGRect(x: 28, y: 43, width: bounds.width - 34, height: 20)
        NSColor.controlAccentColor.withAlphaComponent(0.32).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
        NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
        let badgeBorder = NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4)
        badgeBorder.lineWidth = 0.8
        badgeBorder.stroke()

        let primaryAttrs: [NSAttributedString.Key: Any] = [
            .font: Self.primaryReadoutFont,
            .foregroundColor: NSColor.white
        ]
        let secondaryAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor(white: 0.8, alpha: 1)
        ]
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor(white: 0.62, alpha: 1)
        ]
        (currentFormattedColor as NSString).draw(at: CGPoint(x: 31, y: 46), withAttributes: primaryAttrs)

        let secondaryValue = (colorFormat == .hexUpper || colorFormat == .hexLower)
            ? currentColor.rgbString
            : currentColor.hexString
        let secondaryText = "\(secondaryValue)" as NSString
        secondaryText.draw(at: CGPoint(x: 10, y: 24), withAttributes: secondaryAttrs)

        let coordText = "(\(samplePixelX), \(samplePixelY))" as NSString
        let coordSize = coordText.size(withAttributes: secondaryAttrs)
        coordText.draw(at: CGPoint(x: bounds.width - coordSize.width - 8, y: 24), withAttributes: secondaryAttrs)

        (readoutHintText as NSString).draw(at: CGPoint(x: 10, y: 8), withAttributes: hintAttrs)
    }
}
