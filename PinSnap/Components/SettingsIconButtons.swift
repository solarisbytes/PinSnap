import AppKit

@MainActor
final class SettingsIconButton: NSButton {
    override var wantsUpdateLayer: Bool { false }

    private let symbolName: String
    private let pointSize: CGFloat
    private let symbolWeight: NSFont.Weight
    private let tintProvider: () -> NSColor
    private let showsHoverBackground: Bool
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(
        symbolName: String,
        pointSize: CGFloat,
        weight: NSFont.Weight = .medium,
        size: CGFloat,
        tint: @escaping () -> NSColor = { SettingsPalette.tertiary },
        showsHoverBackground: Bool = true,
        accessibilityLabel: String,
        target: AnyObject?,
        action: Selector?
    ) {
        self.symbolName = symbolName
        self.pointSize = pointSize
        symbolWeight = weight
        tintProvider = tint
        self.showsHoverBackground = showsHoverBackground
        super.init(frame: .zero)
        title = ""
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        imagePosition = .noImage
        setAccessibilityLabel(accessibilityLabel)
        toolTip = accessibilityLabel
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    override var isHighlighted: Bool {
        didSet { needsDisplay = true }
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        needsDisplay = true
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        needsDisplay = true
        return result
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled {
            NSGraphicsContext.current?.cgContext.setAlpha(0.45)
        }
        let color = SettingsPalette.resolved(tintProvider(), appearance: effectiveAppearance)
        if showsHoverBackground, isEnabled, isHovered || isHighlighted {
            let hover = SettingsPalette.resolved(SettingsPalette.hover, appearance: effectiveAppearance)
            hover.setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        if isEnabled, window?.firstResponder === self {
            SettingsFocusRing.draw(in: bounds, cornerRadius: bounds.width / 2, appearance: effectiveAppearance)
        }
        let baseConfig = NSImage.SymbolConfiguration(pointSize: pointSize, weight: symbolWeight)
        let colorConfig = NSImage.SymbolConfiguration(paletteColors: [color])
        let configuration = baseConfig.applying(colorConfig)
        let configured = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        if let image = configured {
            let size = image.size
            let rect = NSRect(
                x: bounds.midX - size.width / 2,
                y: bounds.midY - size.height / 2,
                width: size.width,
                height: size.height
            )
            image.draw(in: rect)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
final class SettingsAddAppButton: NSButton {
    override var wantsUpdateLayer: Bool { false }

    init(title: String, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        imagePosition = .noImage
        setAccessibilityLabel(title)
        heightAnchor.constraint(equalToConstant: 40).isActive = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }

    override var isHighlighted: Bool {
        didSet { needsDisplay = true }
    }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        needsDisplay = true
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        needsDisplay = true
        return result
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        let accent = SettingsPalette.resolved(SettingsPalette.accent, appearance: effectiveAppearance)
        let tertiary = SettingsPalette.resolved(SettingsPalette.tertiary, appearance: effectiveAppearance)
        let hover = SettingsPalette.resolved(SettingsPalette.hover, appearance: effectiveAppearance)
        if isHighlighted, isEnabled {
            hover.setFill()
            NSBezierPath(rect: bounds).fill()
        }
        if isEnabled, window?.firstResponder === self {
            SettingsFocusRing.draw(in: bounds, cornerRadius: 0, appearance: effectiveAppearance)
        }
        let color = isEnabled ? accent : tertiary
        let plusOrigin = NSPoint(x: 14, y: bounds.midY)
        let plusLength: CGFloat = 4.1
        let plus = NSBezierPath()
        plus.move(to: NSPoint(x: plusOrigin.x + 6.5, y: plusOrigin.y + plusLength))
        plus.line(to: NSPoint(x: plusOrigin.x + 6.5, y: plusOrigin.y - plusLength))
        plus.move(to: NSPoint(x: plusOrigin.x + 6.5 - plusLength, y: plusOrigin.y))
        plus.line(to: NSPoint(x: plusOrigin.x + 6.5 + plusLength, y: plusOrigin.y))
        plus.lineWidth = 1.5
        plus.lineCapStyle = .round
        color.setStroke()
        plus.stroke()

        let font = NSFont.systemFont(ofSize: 13)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let textRect = NSRect(
            x: 14 + 13 + 6,
            y: (bounds.height - textSize.height) / 2,
            width: max(0, bounds.width - 33),
            height: textSize.height
        )
        (title as NSString).draw(in: textRect, withAttributes: attributes)
    }
}
