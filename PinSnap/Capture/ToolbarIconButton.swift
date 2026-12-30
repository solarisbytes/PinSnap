import AppKit

/// Interactive toolbar button with hover feedback, accent states, and optional corner badges.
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

    var isProminent = false {
        didSet {
            guard oldValue != isProminent else { return }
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

    /// Paired with explicit width/height constraints by ToolbarView; overrides NSButton's 34pt minimum fitting size.
    var preferredButtonSize = CGSize(width: 30, height: 30)

    override var fittingSize: NSSize {
        preferredButtonSize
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
        title = ""
        imagePosition = .imageOnly
        wantsLayer = true
        toolTip = nil

        layer?.cornerRadius = 8
        layer?.masksToBounds = false
        layer?.borderWidth = 0
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        layer?.shadowRadius = 3
        layer?.shadowOpacity = 0

        dropdownLayer.fillColor = NSColor.clear.cgColor
        dropdownLayer.strokeColor = NSColor(white: 1, alpha: 0.72).cgColor
        dropdownLayer.lineWidth = 1.1
        dropdownLayer.lineCap = .round
        dropdownLayer.lineJoin = .round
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

        // NSButton is flipped (y = 0 at top); bottom-right coordinates use larger y values.
        let chevronPath = CGMutablePath()
        let right = bounds.width - 3
        let bottom = bounds.height - 3
        chevronPath.move(to: CGPoint(x: right - 6, y: bottom - 4.2))
        chevronPath.addLine(to: CGPoint(x: right - 3, y: bottom - 1.6))
        chevronPath.addLine(to: CGPoint(x: right, y: bottom - 4.2))
        dropdownLayer.path = chevronPath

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
            dropdownLayer.strokeColor = NSColor(white: 1, alpha: 0.25).cgColor
            return
        }

        let style = visualStyle()
        layer.backgroundColor = style.background.cgColor
        layer.borderWidth = style.borderWidth
        layer.borderColor = style.border.cgColor
        layer.shadowOpacity = style.shadowOpacity
        contentTintColor = style.tint
        dropdownLayer.strokeColor = NSColor(white: 1, alpha: style.dropdownAlpha).cgColor
        layer.transform = CATransform3DIdentity
    }

    private func visualStyle() -> VisualStyle {
        if isProminent { return prominentVisualStyle() }
        if isActiveHighlight { return activeVisualStyle() }
        if isPressed {
            return flatStyle(background: NSColor(white: 1, alpha: 0.2), tint: normalTintColor, dropdownAlpha: 0.85)
        }
        if isHovered {
            return flatStyle(
                background: NSColor(white: 1, alpha: 0.11),
                tint: normalTintColor.withAlphaComponent(0.96),
                dropdownAlpha: 0.8
            )
        }
        return flatStyle(
            background: .clear,
            tint: normalTintColor.withAlphaComponent(0.84),
            dropdownAlpha: 0.56
        )
    }

    private func prominentVisualStyle() -> VisualStyle {
        let alpha: CGFloat = if isPressed {
            0.78
        } else if isHovered {
            0.9
        } else {
            1
        }
        return flatStyle(
            background: NSColor.controlAccentColor.withAlphaComponent(alpha),
            tint: .white,
            dropdownAlpha: 0.9
        )
    }

    private func flatStyle(background: NSColor, tint: NSColor, dropdownAlpha: CGFloat) -> VisualStyle {
        VisualStyle(
            background: background,
            borderWidth: 0,
            border: .clear,
            shadowOpacity: 0,
            tint: tint,
            dropdownAlpha: dropdownAlpha
        )
    }

    private func activeVisualStyle() -> VisualStyle {
        let alpha: CGFloat = isPressed ? 0.34 : (isHovered ? 0.3 : 0.24)
        let activeTint = NSColor.controlAccentColor.blended(withFraction: 0.22, of: .white)
            ?? NSColor.controlAccentColor
        return VisualStyle(
            background: NSColor.controlAccentColor.withAlphaComponent(alpha),
            borderWidth: 1,
            border: NSColor.controlAccentColor.withAlphaComponent(0.22),
            shadowOpacity: 0,
            tint: activeTint,
            dropdownAlpha: 0.8
        )
    }
}

/// NSStackView's internal button fitting overrides explicit 30pt heights during layout; re-apply slot size after super.
final class ToolbarIconStackView: NSStackView {
    override func layout() {
        super.layout()
        for case let button as ToolbarIconButton in arrangedSubviews {
            let size = button.preferredButtonSize
            let origin = NSPoint(x: button.frame.midX - size.width / 2, y: (bounds.height - size.height) / 2)
            let target = NSRect(origin: origin, size: size)
            if button.frame != target { button.frame = target }
        }
    }
}

final class ToolbarColorSwatchButton: NSButton {
    private let colorLayer = CALayer()
    private let ringLayer = CALayer()

    init(color: SRGBColor) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        colorLayer.cornerRadius = 8
        colorLayer.backgroundColor = color.cgColor
        colorLayer.borderWidth = 1
        colorLayer.borderColor = NSColor(white: 1, alpha: 0.24).cgColor
        layer?.addSublayer(colorLayer)

        ringLayer.cornerRadius = 11
        ringLayer.backgroundColor = NSColor.clear.cgColor
        ringLayer.borderWidth = 1.8
        ringLayer.borderColor = NSColor.white.cgColor
        ringLayer.isHidden = true
        layer?.addSublayer(ringLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.frame = bounds.insetBy(dx: 1, dy: 1)
        colorLayer.frame = bounds.insetBy(dx: 4, dy: 4)
        CATransaction.commit()
    }

    func setSelected(_ selected: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.isHidden = !selected
        CATransaction.commit()
    }
}
