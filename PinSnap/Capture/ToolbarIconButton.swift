import AppKit

/// Interactive toolbar button with hover elevation, capsule background, active accent, and optional corner badges.
@MainActor
final class ToolbarIconButton: NSButton {
    var tooltipText: String = "" {
        didSet { setAccessibilityLabel(tooltipText) }
    }

    var isActiveHighlight = false {
        didSet {
            guard oldValue != isActiveHighlight else { return }
            updateAppearance(animated: false)
        }
    }

    var showsDropdownIndicator = false {
        didSet {
            dropdownLayer.isHidden = !showsDropdownIndicator
            updateBadgeLayout()
        }
    }

    var showsStatusDot = false {
        didSet {
            statusDotLayer.isHidden = !showsStatusDot
            updateBadgeLayout()
        }
    }

    var normalTintColor: NSColor = .white {
        didSet { updateAppearance(animated: false) }
    }

    var onHoverChanged: ((ToolbarIconButton, Bool) -> Void)?
    var onInteractionStart: (() -> Void)?
    var onRightClick: ((ToolbarIconButton) -> Void)?
    var onDropdownBadgeClick: ((ToolbarIconButton) -> Void)?

    private(set) var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?
    let dropdownLayer = CAShapeLayer()
    let statusDotLayer = CALayer()

    private struct VisualStyle {
        let background: NSColor
        let borderWidth: CGFloat
        let border: NSColor
        let shadowOpacity: Float
        let tint: NSColor
        let dropdownAlpha: CGFloat
    }

    override var isEnabled: Bool {
        didSet {
            if !isEnabled, isHovered {
                isHovered = false
                onHoverChanged?(self, false)
            }
            updateAppearance(animated: false)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func setupLayers() {
        bezelStyle = .regularSquare
        isBordered = false
        imagePosition = .imageOnly
        wantsLayer = true
        toolTip = nil

        layer?.cornerRadius = 6
        layer?.masksToBounds = false
        layer?.borderWidth = 0
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        layer?.shadowRadius = 3
        layer?.shadowOpacity = 0

        dropdownLayer.fillColor = NSColor(white: 1, alpha: 0.72).cgColor
        dropdownLayer.isHidden = true
        layer?.addSublayer(dropdownLayer)

        statusDotLayer.backgroundColor = NSColor.controlAccentColor.cgColor
        statusDotLayer.cornerRadius = 2.5
        statusDotLayer.borderWidth = 0.75
        statusDotLayer.borderColor = NSColor(white: 0.12, alpha: 0.9).cgColor
        statusDotLayer.isHidden = true
        layer?.addSublayer(statusDotLayer)

        updateAppearance(animated: false)
    }

    override func layout() {
        super.layout()
        updateBadgeLayout()
        if isHovered || isPressed {
            updateAppearance(animated: false)
        }
    }

    private func updateBadgeLayout() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // NSButton is flipped (y = 0 at top), so bottom-right is (width - 2.5, height - 2.5).
        let cornerPath = CGMutablePath()
        let right = bounds.width - 2.5
        let bottom = bounds.height - 2.5
        cornerPath.move(to: CGPoint(x: right, y: bottom))
        cornerPath.addLine(to: CGPoint(x: right - 4.5, y: bottom))
        cornerPath.addLine(to: CGPoint(x: right, y: bottom - 4.5))
        cornerPath.closeSubpath()
        dropdownLayer.path = cornerPath

        statusDotLayer.frame = CGRect(x: bounds.width - 7, y: 2, width: 5, height: 5)
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard isEnabled else { return }
        isHovered = true
        updateAppearance(animated: true)
        onHoverChanged?(self, true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard isHovered else { return }
        isHovered = false
        updateAppearance(animated: true)
        onHoverChanged?(self, false)
    }

    override func rightMouseDown(with event: NSEvent) {
        onInteractionStart?()
        if let onRightClick, isEnabled {
            onRightClick(self)
            return
        }
        super.rightMouseDown(with: event)
    }

    func isDropdownCornerHit(at point: CGPoint) -> Bool {
        showsDropdownIndicator && point.x >= bounds.width - 9 && point.y >= bounds.height - 9
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        onInteractionStart?()

        let point = convert(event.locationInWindow, from: nil)
        if let onDropdownBadgeClick, isDropdownCornerHit(at: point) {
            onDropdownBadgeClick(self)
            return
        }

        isPressed = true
        updateAppearance(animated: true)
        super.mouseDown(with: event)
        isPressed = false
        updateAppearance(animated: true)
    }

    func setHoveredForTesting(_ hovered: Bool) {
        guard isEnabled else { return }
        isHovered = hovered
        updateAppearance(animated: false)
    }

    func resetHoverState() {
        guard isHovered || isPressed else { return }
        isHovered = false
        isPressed = false
        updateAppearance(animated: false)
    }

    private func updateAppearance(animated: Bool) {
        guard let layer else { return }
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.11)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        applyVisualState(to: layer)
        CATransaction.commit()
    }

    private func applyVisualState(to layer: CALayer) {
        if !isEnabled {
            layer.backgroundColor = NSColor.clear.cgColor
            layer.borderWidth = 0
            layer.borderColor = NSColor.clear.cgColor
            layer.shadowOpacity = 0
            layer.transform = CATransform3DIdentity
            contentTintColor = normalTintColor.withAlphaComponent(0.32)
            dropdownLayer.fillColor = NSColor(white: 1, alpha: 0.25).cgColor
            return
        }

        let style = visualStyle()
        layer.backgroundColor = style.background.cgColor
        layer.borderWidth = style.borderWidth
        layer.borderColor = style.border.cgColor
        layer.shadowOpacity = style.shadowOpacity
        contentTintColor = style.tint
        dropdownLayer.fillColor = NSColor(white: 1, alpha: style.dropdownAlpha).cgColor

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        if isPressed {
            layer.transform = Self.centeredTransform(scale: 0.95, translateY: 0, around: center)
        } else if isHovered {
            layer.transform = Self.centeredTransform(scale: 1.05, translateY: 0.8, around: center)
        } else {
            layer.transform = CATransform3DIdentity
        }
    }

    private func visualStyle() -> VisualStyle {
        if isActiveHighlight {
            let alpha: CGFloat = if isPressed {
                0.78
            } else if isHovered {
                0.98
            } else {
                0.88
            }
            return VisualStyle(
                background: NSColor.controlAccentColor.withAlphaComponent(alpha),
                borderWidth: isHovered ? 1 : 0,
                border: NSColor(white: 1, alpha: isHovered ? 0.26 : 0),
                shadowOpacity: isHovered && !isPressed ? 0.28 : 0,
                tint: .white,
                dropdownAlpha: 0.9
            )
        }
        if isPressed {
            return VisualStyle(
                background: NSColor(white: 1, alpha: 0.24),
                borderWidth: 1,
                border: NSColor(white: 1, alpha: 0.22),
                shadowOpacity: 0,
                tint: normalTintColor,
                dropdownAlpha: 0.92
            )
        }
        if isHovered {
            return VisualStyle(
                background: NSColor(white: 1, alpha: 0.16),
                borderWidth: 1,
                border: NSColor(white: 1, alpha: 0.18),
                shadowOpacity: 0.26,
                tint: normalTintColor,
                dropdownAlpha: 0.92
            )
        }
        return VisualStyle(
            background: .clear,
            borderWidth: 0,
            border: .clear,
            shadowOpacity: 0,
            tint: normalTintColor.withAlphaComponent(0.86),
            dropdownAlpha: 0.62
        )
    }

    private static func centeredTransform(
        scale: CGFloat,
        translateY: CGFloat,
        around center: CGPoint
    ) -> CATransform3D {
        var transform = CATransform3DMakeTranslation(center.x, center.y + translateY, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, -center.x, -center.y, 0)
    }
}
