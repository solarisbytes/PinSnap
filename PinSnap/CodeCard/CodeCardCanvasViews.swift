import AppKit

final class CodeCardStageView: NSView {
    override var isFlipped: Bool { true }
}

/// Interactive vertical edge grip flanking the centered card frame for manual width resizing.
@MainActor
final class CodeCardResizeHandleView: NSView {
    enum Side {
        case left
        case right
    }

    let side: Side
    var onDragBegan: (() -> CGFloat)?
    var onResize: ((CGFloat, _ isFinal: Bool) -> Void)?
    var onResetWidth: (() -> Void)?

    private var isHovered = false
    private var isDragging = false
    private var didDrag = false
    private var dragStartWindowX: CGFloat = 0
    private var dragStartCardWidth: CGFloat = 0
    private var lastProposedWidth: CGFloat?

    init(side: Side) {
        self.side = side
        super.init(frame: .zero)
        toolTip = L10n.tr("codeCard.resize.tooltip")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            resetInteractionState()
        }
    }

    func resetInteractionState() {
        isDragging = false
        didDrag = false
        isHovered = false
        lastProposedWidth = nil
        needsDisplay = true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            resetInteractionState()
            onResetWidth?()
            return
        }
        isDragging = true
        didDrag = false
        dragStartWindowX = event.locationInWindow.x
        dragStartCardWidth = onDragBegan?() ?? CodeCardLayout.minAutoCardWidth
        lastProposedWidth = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let deltaX = event.locationInWindow.x - dragStartWindowX
        if !didDrag, abs(deltaX) <= 0.5 { return }
        didDrag = true
        let signedDelta = side == .right ? deltaX : -deltaX
        let clamped = CodeCardStyle.clampedCustomCardWidth(dragStartCardWidth + signedDelta * 2)
        lastProposedWidth = clamped
        onResize?(clamped, false)
    }

    override func mouseUp(with _: NSEvent) {
        guard isDragging else { return }
        let shouldCommit = didDrag
        let finalWidth = lastProposedWidth
        isDragging = false
        didDrag = false
        lastProposedWidth = nil
        needsDisplay = true
        if shouldCommit, let finalWidth {
            onResize?(finalWidth, true)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let pillWidth: CGFloat = isDragging || isHovered ? 5 : 4
        let visible = visibleRect.isEmpty ? bounds : visibleRect.intersection(bounds)
        let anchorHeight = max(24, visible.height)
        let pillHeight = min(56, max(24, anchorHeight * 0.28))
        let centerX = side == .left ? bounds.maxX - 9 : bounds.minX + 9
        let rawY = visible.midY - pillHeight * 0.5
        let clampedY = min(max(rawY, 6), max(6, bounds.height - pillHeight - 6))
        let pillRect = NSRect(x: centerX - pillWidth * 0.5, y: clampedY, width: pillWidth, height: pillHeight)
        let color = if isDragging {
            NSColor.controlAccentColor.withAlphaComponent(0.85)
        } else if isHovered {
            NSColor.labelColor.withAlphaComponent(0.55)
        } else {
            NSColor.labelColor.withAlphaComponent(0.22)
        }
        color.setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: pillWidth * 0.5, yRadius: pillWidth * 0.5).fill()
    }
}

/// Draws full-width line backdrop bands (highlight, diff, blur) and a single 3px accent bar
/// behind both the inline gutter and text view, covering wrapped continuation lines cleanly.
@MainActor
final class CodeCardShellView: NSView {
    weak var textView: CodeEditorTextView?
    var lineBackdrops: [CodeCardLineBackdrop] = [] {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !lineBackdrops.isEmpty,
              let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        let nsString = textView.string as NSString
        let ranges = CodeLineRangeHelper.lineRanges(in: nsString, limit: CodeCardLayout.maxRenderLines)
        let inset = textView.textContainerInset
        for backdrop in lineBackdrops {
            guard backdrop.lineIndex >= 0, backdrop.lineIndex < ranges.count else { continue }
            let lineRange = ranges[backdrop.lineIndex]
            let lineRect = textView.visualRect(
                for: lineRange,
                layoutManager: layoutManager,
                textContainer: textContainer,
                textLength: nsString.length,
                inset: inset
            )
            let converted = convert(lineRect, from: textView)
            let fullBand = NSRect(
                x: 0,
                y: converted.minY,
                width: bounds.width,
                height: max(1, converted.height)
            )
            guard fullBand.intersects(dirtyRect) else { continue }
            backdrop.fillColor.setFill()
            fullBand.fill()
            if let accent = backdrop.accentColor {
                accent.setFill()
                NSRect(x: 0, y: fullBand.minY, width: 3, height: fullBand.height).fill()
            }
        }
    }
}

@MainActor
final class CodeCardTrafficLightsView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let colors = ["#FF5F56", "#FFBD2E", "#27C93F"]
        let diameter: CGFloat = 12
        let spacing: CGFloat = 8
        for (index, hex) in colors.enumerated() {
            let color = ColorConversion.parseHex(hex)?.color.nsColor ?? .systemRed
            color.setFill()
            NSBezierPath(ovalIn: NSRect(
                x: CGFloat(index) * (diameter + spacing),
                y: 0,
                width: diameter,
                height: diameter
            )).fill()
        }
    }
}

@MainActor
final class CodeCardBackgroundFrameView: NSView {
    var style: CodeCardStyle = .default {
        didSet { needsDisplay = true }
    }

    var cardRect: NSRect = .zero {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard style.padding > 0.5, let context = NSGraphicsContext.current?.cgContext else { return }
        let radius = CodeCardRenderer.clampedCornerRadius(style.cornerRadius, in: bounds)
        let framePath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.addPath(framePath)
        context.clip()
        drawBackground(in: context)
        if cardRect.width > 1, cardRect.height > 1 {
            drawCardShadow(in: context)
        }
        context.restoreGState()

        let borderRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        guard borderRect.width > 0, borderRect.height > 0 else { return }
        let borderRadius = max(0, radius - 0.5)
        let borderPath = CGPath(
            roundedRect: borderRect,
            cornerWidth: borderRadius,
            cornerHeight: borderRadius,
            transform: nil
        )
        let strokeColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
        context.saveGState()
        context.addPath(borderPath)
        context.setStrokeColor(strokeColor)
        context.setLineWidth(1)
        context.strokePath()
        context.restoreGState()
    }

    private func drawBackground(in context: CGContext) {
        switch style.backgroundStyle {
        case .transparent:
            drawCheckerboard(in: bounds, context: context)
        case let .solid(hex):
            let color = ColorConversion.parseHex(hex)?.color ?? SRGBColor(red: 0.12, green: 0.16, blue: 0.23)
            context.setFillColor(color.cgColor)
            context.fill(bounds)
        case let .gradient(preset):
            preset.drawLinearGradient(in: bounds, context: context)
        }
    }

    private func drawCardShadow(in context: CGContext) {
        let shadow = CodeCardLayout.shadowSpec(for: style)
        let radius = CodeCardRenderer.clampedCornerRadius(style.cornerRadius, in: cardRect)
        let cardPath = CGPath(
            roundedRect: cardRect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
        context.saveGState()
        // CGContext.setShadow offset uses base (non-flipped) coordinates where negative Y points downward.
        context.setShadow(
            offset: CGSize(width: 0, height: shadow.offsetY),
            blur: shadow.blur,
            color: NSColor.black.withAlphaComponent(shadow.strength).cgColor
        )
        let windowBG = style.windowChromeStyle.resolvedWindowBackground(for: style.theme)
        context.addPath(cardPath)
        context.setFillColor(windowBG.cgColor)
        context.fillPath()
        context.restoreGState()
    }

    private func drawCheckerboard(in rect: CGRect, context: CGContext) {
        let cell: CGFloat = 10
        let light = NSColor(white: 0.94, alpha: 1.0).cgColor
        let dark = NSColor(white: 0.80, alpha: 1.0).cgColor
        let cols = Int(ceil(rect.width / cell))
        let rows = Int(ceil(rect.height / cell))
        for row in 0 ..< rows {
            for col in 0 ..< cols {
                context.setFillColor((row + col).isMultiple(of: 2) ? light : dark)
                context.fill(CGRect(
                    x: rect.minX + CGFloat(col) * cell,
                    y: rect.minY + CGFloat(row) * cell,
                    width: cell,
                    height: cell
                ))
            }
        }
    }
}

extension CodeCardGradientPreset {
    func drawLinearGradient(in rect: CGRect, context: CGContext) {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(
                  colorsSpace: colorSpace,
                  colors: [startColor.cgColor, endColor.cgColor] as CFArray,
                  locations: [0.0, 1.0]
              )
        else {
            context.setFillColor(startColor.cgColor)
            context.fill(rect)
            return
        }
        let radians = angleDegrees * .pi / 180.0
        let dx = cos(radians)
        let dy = -sin(radians)
        let halfDiag = hypot(rect.width, rect.height) * 0.5
        let center = CGPoint(x: rect.midX, y: rect.midY)
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: center.x - dx * halfDiag, y: center.y - dy * halfDiag),
            end: CGPoint(x: center.x + dx * halfDiag, y: center.y + dy * halfDiag),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
}
