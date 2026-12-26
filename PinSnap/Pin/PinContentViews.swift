import AppKit

@MainActor
final class ImagePinView: NSView {
    private var cgImage: CGImage
    var orientation: PinOrientation = .identity {
        didSet { needsDisplay = true }
    }

    var cornerRadius: CGFloat = PinGeometry.defaultCornerRadius {
        didSet {
            guard cornerRadius != oldValue else { return }
            needsDisplay = true
        }
    }

    func updateImage(_ image: CGImage) {
        cgImage = image
        needsDisplay = true
    }

    var rotationQuarterTurns: Int {
        get { orientation.quarterTurns }
        set { orientation.quarterTurns = PinGeometry.normalizedQuarterTurns(newValue) }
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

        let clampedRadius = min(max(0, cornerRadius), min(bounds.width, bounds.height) * 0.5)
        if clampedRadius > 0 {
            let clipPath = CGPath(
                roundedRect: bounds,
                cornerWidth: clampedRadius,
                cornerHeight: clampedRadius,
                transform: nil
            )
            context.addPath(clipPath)
            context.clip()
        }

        let drawSize = PinGeometry.applyOrientation(orientation, in: context, outputSize: bounds.size)
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(origin: .zero, size: drawSize))
    }
}

@MainActor
final class ColorCardPinView: NSView {
    private let hex: String
    private let color: SRGBColor
    var cornerRadius: CGFloat = PinGeometry.defaultCornerRadius {
        didSet {
            guard cornerRadius != oldValue else { return }
            needsDisplay = true
        }
    }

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
        let clampedRadius = min(max(0, cornerRadius), min(bounds.width, bounds.height) * 0.5)
        let cardPath = NSBezierPath(roundedRect: bounds, xRadius: clampedRadius, yRadius: clampedRadius)
        color.nsColor.setFill()
        cardPath.fill()

        let borderRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        guard borderRect.width > 0, borderRect.height > 0 else { return }
        let borderRadius = max(0, clampedRadius - 0.5)
        let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: borderRadius, yRadius: borderRadius)
        NSColor(white: color.relativeLuminance > 0.55 ? 0 : 1, alpha: 0.16).setStroke()
        borderPath.lineWidth = 1
        borderPath.stroke()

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
    private let truncationBanner = NSTextField(labelWithString: L10n.tr("pin.text.truncatedBanner"))
    var cornerRadius: CGFloat = PinGeometry.defaultCornerRadius {
        didSet { layer?.cornerRadius = max(0, cornerRadius) }
    }

    init(text: String) {
        super.init(frame: .zero)
        configureAppearanceAndScrollView(isTruncated: false)
        textView.string = text
    }

    init(richText: PinRichTextPayload) {
        super.init(frame: .zero)
        configureAppearanceAndScrollView(isTruncated: richText.isTruncated)
        textView.textStorage?.setAttributedString(RichTextSanitizer.makeAttributedString(from: richText))
    }

    private func configureAppearanceAndScrollView(isTruncated: Bool) {
        // Fixed light paper appearance with high-contrast dark body text so dynamic .labelColor does not turn white in
        // dark mode and make text invisible on the white background.
        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        layer?.cornerRadius = max(0, cornerRadius)
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 0.98, alpha: 0.97).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 0, alpha: 0.12).cgColor

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = NSColor(white: 0.12, alpha: 1.0)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        addSubview(scrollView)

        truncationBanner.font = .systemFont(ofSize: 10, weight: .medium)
        truncationBanner.textColor = NSColor(white: 0.35, alpha: 1.0)
        truncationBanner.alignment = .center
        truncationBanner.drawsBackground = true
        truncationBanner.backgroundColor = NSColor(white: 0.93, alpha: 1.0)
        truncationBanner.isHidden = !isTruncated
        truncationBanner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(truncationBanner)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(
                equalTo: isTruncated ? truncationBanner.topAnchor : bottomAnchor
            ),
            truncationBanner.leadingAnchor.constraint(equalTo: leadingAnchor),
            truncationBanner.trailingAnchor.constraint(equalTo: trailingAnchor),
            truncationBanner.bottomAnchor.constraint(equalTo: bottomAnchor),
            truncationBanner.heightAnchor.constraint(equalToConstant: isTruncated ? 20 : 0)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        let localPoint = convert(point, from: superview)
        // Keep the vertical scroller and wheel interactive; pass drag/double-click/right-click in the body area to
        // PinContainerView.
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

    static func preferredSize(for richText: PinRichTextPayload, visibleFrame: CGRect) -> CGSize {
        let base = preferredSize(for: richText.plainText, visibleFrame: visibleFrame)
        let maxHeight = max(visibleFrame.height * 0.7, 120)
        let extraHeight: CGFloat = richText.isTruncated ? 28 : 12
        return CGSize(width: base.width, height: min(base.height + extraHeight, maxHeight))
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
