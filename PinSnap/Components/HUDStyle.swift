import AppKit

/// Shared visual tokens for dark overlay surfaces (capture toolbar, HUD panels, tooltips, badges).
/// Keeping these values in one place prevents each floating panel from hand-tuning its own
/// translucent gray, border alpha, radius, and shadow.
@MainActor
enum HUDStyle {
    @MainActor
    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let large: CGFloat = 12
    }

    @MainActor
    enum Font {
        static let caption = NSFont.systemFont(ofSize: 11, weight: .medium)
        static let body = NSFont.systemFont(ofSize: 12, weight: .medium)
        static let title = NSFont.systemFont(ofSize: 13, weight: .semibold)
        static let mono = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    }

    static let surface = NSColor(white: 0.11, alpha: 0.94)
    static let surfaceStrong = NSColor(white: 0.09, alpha: 0.96)
    static let surfaceTranslucent = NSColor(white: 0.11, alpha: 0.88)
    static let border = NSColor(white: 1, alpha: 0.16)
    static let borderStrong = NSColor(white: 1, alpha: 0.22)
    static let separator = NSColor(white: 1, alpha: 0.12)
    static let primaryText = NSColor(white: 0.96, alpha: 1)
    static let secondaryText = NSColor(white: 0.72, alpha: 1)
    static let tertiaryText = NSColor(white: 0.62, alpha: 1)
    static let hoverFill = NSColor(white: 1, alpha: 0.11)
    static let pressedFill = NSColor(white: 1, alpha: 0.20)
    static let subtleFill = NSColor(white: 1, alpha: 0.06)
    static let selectedFill = NSColor(white: 1, alpha: 0.16)
    static let shadowColor = NSColor.black.cgColor
    static let dimMask = NSColor(white: 0, alpha: 0.45)

    static func applySurface(
        to view: NSView,
        cornerRadius: CGFloat = Radius.medium,
        fill: NSColor = surface,
        borderColor: NSColor = border
    ) {
        view.wantsLayer = true
        view.layer?.backgroundColor = fill.cgColor
        view.layer?.cornerRadius = cornerRadius
        view.layer?.borderWidth = 1
        view.layer?.borderColor = borderColor.cgColor
        view.layer?.masksToBounds = true
    }

    static func drawSurface(
        in rect: CGRect,
        cornerRadius: CGFloat = Radius.medium,
        fill: NSColor = surface,
        borderColor: NSColor = border
    ) {
        let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
        fill.setFill()
        path.fill()
        borderColor.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    static func applyShadow(
        to layer: CALayer?,
        opacity: Float,
        radius: CGFloat,
        offsetY: CGFloat
    ) {
        layer?.shadowColor = shadowColor
        layer?.shadowOpacity = opacity
        layer?.shadowRadius = radius
        layer?.shadowOffset = CGSize(width: 0, height: offsetY)
    }

    static func configureHUDChipButtonChrome(
        _ button: NSButton,
        background: NSColor,
        minWidth: CGFloat,
        height: CGFloat = 26,
        constraintPriority: NSLayoutConstraint.Priority? = nil
    ) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = Radius.small
        button.layer?.backgroundColor = background.cgColor
        button.translatesAutoresizingMaskIntoConstraints = false
        let heightConstraint = button.heightAnchor.constraint(equalToConstant: height)
        let widthConstraint = button.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth)
        if let constraintPriority {
            heightConstraint.priority = constraintPriority
            widthConstraint.priority = constraintPriority
            button.setContentCompressionResistancePriority(constraintPriority, for: .horizontal)
            button.setContentCompressionResistancePriority(constraintPriority, for: .vertical)
        }
        NSLayoutConstraint.activate([heightConstraint, widthConstraint])
    }

    static func drawCheckerboard(in rect: CGRect, context: CGContext, cell: CGFloat = 10) {
        let light = NSColor(white: 0.94, alpha: 1).cgColor
        let dark = NSColor(white: 0.80, alpha: 1).cgColor
        let cols = max(1, Int(ceil(rect.width / cell)))
        let rows = max(1, Int(ceil(rect.height / cell)))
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
