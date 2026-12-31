import AppKit

// MARK: - Buttons

enum SettingsButtonStyle {
    case secondary
    case small
    case plain
    case smallPlain
    case primary
    case danger
}

@MainActor
final class SettingsButton: NSButton {
    override var wantsUpdateLayer: Bool { false }

    let style: SettingsButtonStyle

    init(title: String, style: SettingsButtonStyle, target: AnyObject? = nil, action: Selector? = nil) {
        self.style = style
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        configure()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private var fontSize: CGFloat {
        switch style {
        case .small, .smallPlain: 12
        default: 12.5
        }
    }

    private var horizontalPadding: CGFloat {
        switch style {
        case .small: 10
        case .smallPlain: 6
        case .plain: 6
        case .secondary, .primary, .danger: 12
        }
    }

    private var controlHeight: CGFloat {
        switch style {
        case .small, .smallPlain: 24
        default: 26
        }
    }

    override var intrinsicContentSize: NSSize {
        let font = NSFont.systemFont(ofSize: fontSize)
        let textWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        return NSSize(width: textWidth + horizontalPadding * 2, height: controlHeight)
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

    override func draw(_: NSRect) {
        let rect = bounds.insetBy(dx: 0.25, dy: 0.25)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled {
            NSGraphicsContext.current?.cgContext.setAlpha(0.45)
        }
        drawSurface(in: path)
        drawTitle()
        if isEnabled, window?.firstResponder === self {
            SettingsFocusRing.draw(in: bounds, cornerRadius: 6, appearance: effectiveAppearance)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawSurface(in path: NSBezierPath) {
        switch style {
        case .secondary, .small:
            drawBorderedSurface(in: path)
        case .plain, .smallPlain:
            drawHoverSurfaceIfNeeded(in: path)
        case .primary:
            fill(path, with: SettingsPalette.accent)
        case .danger:
            fill(path, with: SettingsPalette.red)
        }
    }

    private func drawBorderedSurface(in path: NSBezierPath) {
        let background = SettingsPalette.resolved(
            SettingsPalette.controlBackground,
            appearance: effectiveAppearance
        )
        let border = SettingsPalette.resolved(
            window?.firstResponder === self ? SettingsPalette.accent : SettingsPalette.controlBorder,
            appearance: effectiveAppearance
        )
        let shadowColor = SettingsPalette.resolved(
            SettingsPalette.controlShadow,
            appearance: effectiveAppearance
        )
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = shadowColor
        shadow.shadowBlurRadius = 1
        shadow.shadowOffset = NSSize(width: 0, height: 0.5)
        shadow.set()
        background.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        if !isEnabled {
            NSGraphicsContext.current?.cgContext.setAlpha(0.45)
        }
        if isHighlighted {
            NSColor.black.withAlphaComponent(0.04).setFill()
            path.fill()
        }
        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawHoverSurfaceIfNeeded(in path: NSBezierPath) {
        guard isHighlighted else { return }
        fill(path, with: SettingsPalette.hover)
    }

    private func fill(_ path: NSBezierPath, with color: NSColor) {
        let resolved = SettingsPalette.resolved(color, appearance: effectiveAppearance)
        resolved.setFill()
        path.fill()
    }

    private func drawTitle() {
        let textColor: NSColor = switch style {
        case .plain, .smallPlain:
            SettingsPalette.resolved(SettingsPalette.accent, appearance: effectiveAppearance)
        case .primary, .danger:
            .white
        default:
            SettingsPalette.resolved(SettingsPalette.label, appearance: effectiveAppearance)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let textRect = NSRect(
            x: 0,
            y: (bounds.height - textSize.height) / 2,
            width: bounds.width,
            height: textSize.height
        )
        (title as NSString).draw(in: textRect, withAttributes: attributes)
    }
}
