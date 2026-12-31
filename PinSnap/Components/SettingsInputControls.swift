import AppKit

// MARK: - Text field

final class SettingsTextFieldCell: NSTextFieldCell {
    var horizontalInset: CGFloat = 8

    static func make(horizontalInset: CGFloat = 8) -> SettingsTextFieldCell {
        let cell = SettingsTextFieldCell(textCell: "")
        cell.horizontalInset = horizontalInset
        cell.isEditable = true
        cell.isSelectable = true
        cell.isScrollable = true
        cell.wraps = false
        cell.usesSingleLineMode = true
        cell.isBordered = false
        cell.isBezeled = false
        cell.drawsBackground = false
        return cell
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        centeredRect(forBounds: rect)
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        centeredRect(forBounds: rect)
    }

    private func centeredRect(forBounds rect: NSRect) -> NSRect {
        let textHeight = min(cellSize(forBounds: rect).height, rect.height)
        return NSRect(
            x: rect.minX + horizontalInset,
            y: rect.minY + (rect.height - textHeight) / 2,
            width: max(0, rect.width - horizontalInset * 2),
            height: textHeight
        )
    }
}

@MainActor
final class SettingsTextField: NSTextField {
    var isInvalid = false {
        didSet { updateAppearance() }
    }

    private let fieldHeight: CGFloat
    private var isEditing = false

    init(string: String = "", height: CGFloat = 26) {
        fieldHeight = height
        super.init(frame: .zero)
        configure()
        stringValue = string
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false
        cell = SettingsTextFieldCell.make()
        isEditable = true
        isSelectable = true
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        font = .systemFont(ofSize: 13)
        textColor = SettingsPalette.label
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.5
        layer?.masksToBounds = false
        heightAnchor.constraint(equalToConstant: fieldHeight).isActive = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(editingBegan),
            name: NSControl.textDidBeginEditingNotification,
            object: self
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(editingEnded),
            name: NSControl.textDidEndEditingNotification,
            object: self
        )
        updateAppearance()
    }

    override func layout() {
        super.layout()
        updateShadowPath()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    @objc
    private func editingBegan() {
        isEditing = true
        updateAppearance()
    }

    @objc
    private func editingEnded() {
        isEditing = false
        updateAppearance()
    }

    private func updateAppearance() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let bg = SettingsPalette.resolved(SettingsPalette.fieldBackground, appearance: effectiveAppearance)
            let border: NSColor
            let shadow: NSColor?
            if isInvalid {
                border = SettingsPalette.resolved(SettingsPalette.red, appearance: effectiveAppearance)
                shadow = SettingsPalette.resolved(SettingsPalette.red, appearance: effectiveAppearance)
                    .withAlphaComponent(0.18)
            } else if isEditing {
                border = SettingsPalette.resolved(SettingsPalette.accent, appearance: effectiveAppearance)
                shadow = SettingsPalette.resolved(SettingsPalette.accentSoft, appearance: effectiveAppearance)
            } else {
                border = SettingsPalette.resolved(SettingsPalette.controlBorder, appearance: effectiveAppearance)
                shadow = nil
            }
            layer.backgroundColor = bg.cgColor
            layer.borderColor = border.cgColor
            if let shadow {
                layer.shadowColor = shadow.cgColor
                layer.shadowOpacity = 1
                layer.shadowRadius = 2.5
                layer.shadowOffset = .zero
            } else {
                layer.shadowOpacity = 0
                layer.shadowPath = nil
            }
            updateShadowPath()
        }
    }

    private func updateShadowPath() {
        guard isEditing || isInvalid, let layer else { return }
        layer.shadowPath = CGPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            cornerWidth: 6,
            cornerHeight: 6,
            transform: nil
        )
    }
}

// MARK: - Slider

@MainActor
final class SettingsSlider: NSSlider {
    convenience init(
        value: Double,
        minValue: Double,
        maxValue: Double,
        target: AnyObject?,
        action: Selector?
    ) {
        self.init(frame: .zero)
        self.minValue = minValue
        self.maxValue = maxValue
        doubleValue = value
        self.target = target
        self.action = action
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        focusRingType = .none
        heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }

    override var doubleValue: Double {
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
        let trackHeight: CGFloat = 4
        let trackRect = NSRect(
            x: 0,
            y: bounds.midY - trackHeight / 2,
            width: bounds.width,
            height: trackHeight
        )
        let range = maxValue - minValue
        let fraction = range > 0 ? CGFloat((doubleValue - minValue) / range) : 0
        let clamped = min(max(fraction, 0), 1)
        let thumbSize: CGFloat = 15
        let thumbRect = NSRect(
            x: (bounds.width - thumbSize) * clamped,
            y: bounds.midY - thumbSize / 2,
            width: thumbSize,
            height: thumbSize
        )
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled {
            NSGraphicsContext.current?.cgContext.setAlpha(0.4)
        }
        drawTrack(trackRect: trackRect, thumbMidX: thumbRect.midX)
        drawThumb(thumbRect: thumbRect)
        if isEnabled, window?.firstResponder === self {
            SettingsFocusRing.draw(in: bounds, cornerRadius: 6, appearance: effectiveAppearance)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawTrack(trackRect: NSRect, thumbMidX: CGFloat) {
        let off = SettingsPalette.resolved(SettingsPalette.switchOff, appearance: effectiveAppearance)
        let accent = SettingsPalette.resolved(SettingsPalette.accent, appearance: effectiveAppearance)
        let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: 2, yRadius: 2)
        off.setFill()
        trackPath.fill()

        NSGraphicsContext.saveGraphicsState()
        trackPath.addClip()
        accent.setFill()
        NSRect(
            x: 0,
            y: trackRect.minY,
            width: thumbMidX,
            height: trackRect.height
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawThumb(thumbRect: NSRect) {
        let thumbShadow = SettingsPalette.resolved(
            SettingsPalette.thumbShadow,
            appearance: effectiveAppearance
        )
        let thumbBorder = SettingsPalette.resolved(
            SettingsPalette.thumbBorder,
            appearance: effectiveAppearance
        )
        let thumbPath = NSBezierPath(ovalIn: thumbRect)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = thumbShadow
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: 1)
        shadow.set()
        NSColor.white.setFill()
        thumbPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        thumbBorder.setStroke()
        thumbPath.lineWidth = 0.5
        thumbPath.stroke()
    }
}
