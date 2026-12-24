import AppKit
import CoreGraphics

/// 取色放大镜视图：最近邻采样显示局部像素格、准星、sRGB HEX 与 RGB。
/// 忽略鼠标事件，不抢焦点，靠近边缘时自动翻转到光标另一侧。
@MainActor
final class MagnifierView: NSView {
    private let sourceImage: CGImage
    private let imagePixelSize: CGSize
    private let screenSize: CGSize
    private let sampleRadius = 6 // 13×13 像素网格

    private(set) var currentColor: SRGBColor = .black
    private var samplePixelX = 0
    private var samplePixelY = 0

    static let panelSize = CGSize(width: 152, height: 186)

    init(image: CGImage, screenSize: CGSize) {
        sourceImage = image
        imagePixelSize = CGSize(width: image.width, height: image.height)
        self.screenSize = screenSize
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
        guard screenSize.width > 0, screenSize.height > 0 else { return }
        let scaleX = imagePixelSize.width / screenSize.width
        let scaleY = imagePixelSize.height / screenSize.height

        let rawX = Int((point.x * scaleX).rounded(.down))
        let topOffsetY = screenSize.height - point.y
        let rawY = Int((topOffsetY * scaleY).rounded(.down))

        samplePixelX = min(max(rawX, 0), max(sourceImage.width - 1, 0))
        samplePixelY = min(max(rawY, 0), max(sourceImage.height - 1, 0))

        if let color = ColorConversion.sRGBPixelColor(in: sourceImage, x: samplePixelX, y: samplePixelY) {
            currentColor = color
        }

        frame = Self.preferredFrame(near: point, in: containerBounds)
        isHidden = false
        needsDisplay = true
    }

    /// 靠近右/下边缘时自动翻转到光标另一侧。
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

        let infoHeight: CGFloat = 46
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
        let imageBounds = CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
        let validRect = srcRect.intersection(imageBounds)

        context.saveGState()
        context.clip(to: previewRect)
        context.interpolationQuality = .none

        NSColor.black.setFill()
        NSBezierPath(rect: previewRect).fill()

        let cellW = previewRect.width / CGFloat(gridCount)
        let cellH = previewRect.height / CGFloat(gridCount)
        let hasPatch = !validRect.isNull && validRect.width >= 1 && validRect.height >= 1
        if hasPatch, let patch = sourceImage.cropping(to: validRect) {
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
        let swatchRect = CGRect(x: 10, y: 15, width: 16, height: 16)
        let swatchPath = NSBezierPath(roundedRect: swatchRect, xRadius: 3, yRadius: 3)
        currentColor.nsColor.setFill()
        swatchPath.fill()
        NSColor(white: 1, alpha: 0.4).setStroke()
        swatchPath.lineWidth = 1
        swatchPath.stroke()

        let hexAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let rgbAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor(white: 0.8, alpha: 1)
        ]
        (currentColor.hexString as NSString).draw(at: CGPoint(x: 34, y: 24), withAttributes: hexAttrs)
        (currentColor.rgbString as NSString).draw(at: CGPoint(x: 34, y: 9), withAttributes: rgbAttrs)
    }
}
