import AppKit

@MainActor
final class ImagePinView: NSView {
    private let cgImage: CGImage
    var rotationQuarterTurns: Int = 0 {
        didSet { needsDisplay = true }
    }

    init(image: CGImage) {
        cgImage = image
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }

        let turns = PinGeometry.normalizedQuarterTurns(rotationQuarterTurns)
        let drawSize: CGSize
        switch turns {
        case 1:
            context.translateBy(x: 0, y: bounds.height)
            context.rotate(by: -.pi / 2)
            drawSize = CGSize(width: bounds.height, height: bounds.width)
        case 2:
            context.translateBy(x: bounds.width, y: bounds.height)
            context.rotate(by: .pi)
            drawSize = bounds.size
        case 3:
            context.translateBy(x: bounds.width, y: 0)
            context.rotate(by: .pi / 2)
            drawSize = CGSize(width: bounds.height, height: bounds.width)
        default:
            drawSize = bounds.size
        }

        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(origin: .zero, size: drawSize))
    }
}

@MainActor
final class ColorCardPinView: NSView {
    private let hex: String
    private let color: SRGBColor

    init(hex: String, color: SRGBColor) {
        self.hex = hex
        self.color = color
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let cardPath = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        color.nsColor.setFill()
        cardPath.fill()

        NSColor(white: color.relativeLuminance > 0.55 ? 0 : 1, alpha: 0.16).setStroke()
        cardPath.lineWidth = 1
        cardPath.stroke()

        let textColor = color.contrastingTextColor
        let hexAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: min(max(bounds.height * 0.16, 12), 28), weight: .semibold),
            .foregroundColor: textColor
        ]
        let rgbAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: min(max(bounds.height * 0.085, 10), 14), weight: .regular),
            .foregroundColor: textColor.withAlphaComponent(0.82)
        ]

        let hexStr = hex as NSString
        let subtitle = color.alpha < 0.999
            ? "\(color.rgbString) · \(Int((color.alpha * 100).rounded()))%"
            : color.rgbString
        let rgbStr = subtitle as NSString
        let hexSize = hexStr.size(withAttributes: hexAttr)
        let rgbSize = rgbStr.size(withAttributes: rgbAttr)
        let totalHeight = hexSize.height + 4 + rgbSize.height
        let baseY = (bounds.height - totalHeight) / 2

        hexStr.draw(
            at: CGPoint(x: (bounds.width - hexSize.width) / 2, y: baseY + rgbSize.height + 4),
            withAttributes: hexAttr
        )
        rgbStr.draw(
            at: CGPoint(x: (bounds.width - rgbSize.width) / 2, y: baseY),
            withAttributes: rgbAttr
        )
    }
}

@MainActor
private final class PinTextScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let pinWindow = window as? PinWindow {
            pinWindow.handleScroll(with: event)
            return
        }
        super.scrollWheel(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        superview?.superview?.rightMouseDown(with: event)
    }
}

@MainActor
final class TextCardPinView: NSView {
    private let scrollView = PinTextScrollView()
    private let textView = NSTextView()

    init(text: String) {
        super.init(frame: .zero)
        // 固定浅色纸张外观与高对比度深色正文，避免深色模式下动态 .labelColor 变白导致白底白字。
        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 0.98, alpha: 0.97).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 0, alpha: 0.12).cgColor

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]

        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = NSColor(white: 0.12, alpha: 1.0)
        textView.string = text
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        let localPoint = convert(point, from: superview)
        // 保持垂直滚动条与滚轮可交互；正文区域的拖拽/双击/右键交给 PinContainerView。
        if let scroller = scrollView.verticalScroller, !scroller.isHidden {
            let scrollerPoint = scroller.convert(localPoint, from: self)
            if scroller.bounds.contains(scrollerPoint) {
                return scroller.hitTest(scrollerPoint)
            }
        }
        if let event = NSApp.currentEvent, event.type == .scrollWheel {
            return scrollView
        }
        return nil
    }

    static func preferredSize(for text: String, visibleFrame: CGRect) -> CGSize {
        let maxWidth: CGFloat = 480
        let minWidth: CGFloat = 180
        let maxHeight = max(visibleFrame.height * 0.7, 120)
        let paddingX: CGFloat = 28
        let paddingY: CGFloat = 24

        let font = NSFont.systemFont(ofSize: 13)
        let maxContentWidth = maxWidth - paddingX
        let bounding = (text as NSString).boundingRect(
            with: CGSize(width: maxContentWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let width = min(max(ceil(bounding.width) + paddingX, minWidth), maxWidth)
        let height = min(max(ceil(bounding.height) + paddingY, 56), maxHeight)
        return CGSize(width: width, height: height)
    }
}

@MainActor
final class PinHUDBadgeView: NSView {
    var text: String = "" {
        didSet { needsDisplay = true }
    }

    override var fittingSize: CGSize {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        return CGSize(width: ceil(size.width) + 18, height: ceil(size.height) + 10)
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let bg = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        NSColor(white: 0.1, alpha: 0.85).setFill()
        bg.fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let str = text as NSString
        let size = str.size(withAttributes: attributes)
        str.draw(
            at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
            withAttributes: attributes
        )
    }
}
