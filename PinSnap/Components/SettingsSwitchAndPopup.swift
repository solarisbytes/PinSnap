import AppKit

// MARK: - Switch

/// Flat 32x19 switch matching the settings design mockup.
@MainActor
final class SettingsSwitch: NSSwitch {
    override var wantsUpdateLayer: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        controlSize = .small
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        setAccessibilityValue(NSNumber(value: state == .on ? 1 : 0))
        hideHostingContent()
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        subview.isHidden = true
    }

    override func layout() {
        super.layout()
        hideHostingContent()
    }

    private func hideHostingContent() {
        for subview in subviews {
            subview.isHidden = true
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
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

    override func performClick(_: Any?) {
        toggle()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window else { return }
        window.makeFirstResponder(self)
        let start = convert(event.locationInWindow, from: nil)
        guard bounds.contains(start) else { return }
        var toggles = false
        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] next, stop in
            guard let self, let next else { return }
            let point = convert(next.locationInWindow, from: nil)
            toggles = bounds.contains(point)
            if next.type == .leftMouseUp {
                stop.pointee = true
            }
        }
        if toggles {
            toggle()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 {
            toggle()
        } else {
            super.keyDown(with: event)
        }
    }

    private func toggle() {
        guard isEnabled else { return }
        state = state == .on ? .off : .on
        if let action {
            _ = sendAction(action, to: target)
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 38, height: 25)
    }

    override var state: NSControl.StateValue {
        didSet {
            needsDisplay = true
            setAccessibilityValue(NSNumber(value: state == .on ? 1 : 0))
        }
    }

    override var isEnabled: Bool {
        didSet {
            needsDisplay = true
            setAccessibilityEnabled(isEnabled)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        let trackRect = bounds.insetBy(dx: 3, dy: 3)
        let isOn = state == .on
        let trackColor = SettingsPalette.resolved(
            isOn ? SettingsPalette.accent : SettingsPalette.switchOff,
            appearance: effectiveAppearance
        )
        let thumbShadow = SettingsPalette.resolved(
            SettingsPalette.thumbShadow,
            appearance: effectiveAppearance
        )

        NSGraphicsContext.saveGraphicsState()
        if !isEnabled {
            NSGraphicsContext.current?.cgContext.setAlpha(0.42)
        }
        if isEnabled, window?.firstResponder === self {
            SettingsFocusRing.draw(
                in: bounds,
                cornerRadius: 12.5,
                appearance: effectiveAppearance,
                lineWidth: 3
            )
        }
        trackColor.setFill()
        NSBezierPath(roundedRect: trackRect, xRadius: 9.5, yRadius: 9.5).fill()

        let thumbRect = NSRect(
            x: isOn ? trackRect.maxX - 2 - 15 : trackRect.minX + 2,
            y: trackRect.midY - 7.5,
            width: 15,
            height: 15
        )
        let shadow = NSShadow()
        shadow.shadowColor = thumbShadow
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: thumbRect).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Popup

/// Bordered select control matching the 26pt design select.
@MainActor
final class SettingsPopUpButton: NSPopUpButton {
    override var wantsUpdateLayer: Bool { false }

    override init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
        super.init(frame: buttonFrame, pullsDown: flag)
        configure()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        focusRingType = .none
        controlSize = .regular
        font = .systemFont(ofSize: 12.5)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    override var intrinsicContentSize: NSSize {
        let title = titleOfSelectedItem ?? title
        let width = ceil((title as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 12.5)]).width)
        return NSSize(width: max(96, width + 36), height: 26)
    }

    override func addItem(withTitle title: String) {
        super.addItem(withTitle: title)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func select(_ item: NSMenuItem?) {
        super.select(item)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func selectItem(at index: Int) {
        super.selectItem(at: index)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func selectItem(withTitle title: String) {
        super.selectItem(withTitle: title)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override var acceptsFirstResponder: Bool { true }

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
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled {
            NSGraphicsContext.current?.cgContext.setAlpha(0.45)
        }
        drawSurface()
        drawTitle()
        drawChevron()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawSurface() {
        let rect = bounds.insetBy(dx: 0.25, dy: 0.25)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        let bg = SettingsPalette.resolved(SettingsPalette.controlBackground, appearance: effectiveAppearance)
        let border = SettingsPalette.resolved(
            window?.firstResponder === self ? SettingsPalette.accent : SettingsPalette.controlBorder,
            appearance: effectiveAppearance
        )
        let shadowColor = SettingsPalette.resolved(SettingsPalette.controlShadow, appearance: effectiveAppearance)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = shadowColor
        shadow.shadowBlurRadius = 1
        shadow.shadowOffset = NSSize(width: 0, height: 0.5)
        shadow.set()
        bg.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()
        if isEnabled, window?.firstResponder === self {
            SettingsFocusRing.draw(in: bounds, cornerRadius: 6, appearance: effectiveAppearance)
        }
    }

    private func drawTitle() {
        let title = titleOfSelectedItem ?? title
        let textColor = SettingsPalette.resolved(SettingsPalette.label, appearance: effectiveAppearance)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 12.5),
            .foregroundColor: textColor
        ]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let textRect = NSRect(
            x: 9,
            y: (bounds.height - textSize.height) / 2,
            width: max(0, bounds.width - 36),
            height: textSize.height
        )
        (title as NSString).draw(in: textRect, withAttributes: attributes)
    }

    private func drawChevron() {
        let chevronColor = SettingsPalette.resolved(SettingsPalette.secondary, appearance: effectiveAppearance)
        let chevron = NSBezierPath()
        let originX = bounds.width - 18
        let midY = bounds.midY
        chevron.move(to: NSPoint(x: originX + 2.2, y: midY - 1.2))
        chevron.line(to: NSPoint(x: originX + 5, y: midY + 1.6))
        chevron.line(to: NSPoint(x: originX + 7.8, y: midY - 1.2))
        chevron.lineWidth = 1.5
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        chevronColor.setStroke()
        chevron.stroke()
    }
}
