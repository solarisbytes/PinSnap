import AppKit

final class ToolbarColorSwatchButton: NSButton {
    private let colorLayer = CALayer()
    private let ringLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isSelectedSwatch = false

    override var isEnabled: Bool {
        didSet {
            if !isEnabled { isHovered = false }
            window?.invalidateCursorRects(for: self)
            updateRingAppearance()
        }
    }

    init(color: SRGBColor) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        colorLayer.cornerRadius = 9
        colorLayer.backgroundColor = color.cgColor
        colorLayer.borderWidth = 1
        colorLayer.borderColor = HUDStyle.borderStrong.cgColor
        layer?.addSublayer(colorLayer)

        ringLayer.backgroundColor = NSColor.clear.cgColor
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
        let ringSide = min(25, min(bounds.width, bounds.height))
        let colorSide = ringSide * 18 / 25
        ringLayer.cornerRadius = ringSide / 2
        ringLayer.borderWidth = min(1.8, ringSide * 1.8 / 25)
        ringLayer.frame = CGRect(
            x: bounds.midX - ringSide / 2,
            y: bounds.midY - ringSide / 2,
            width: ringSide,
            height: ringSide
        )
        colorLayer.cornerRadius = colorSide / 2
        colorLayer.frame = CGRect(
            x: bounds.midX - colorSide / 2,
            y: bounds.midY - colorSide / 2,
            width: colorSide,
            height: colorSide
        )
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

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        updateRingAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        updateRingAppearance()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: ToolbarCursorPolicy.cursor(isEnabled: isEnabled).nsCursor)
    }

    func setSelected(_ selected: Bool) {
        isSelectedSwatch = selected
        updateRingAppearance()
    }

    private func updateRingAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.isHidden = !(isSelectedSwatch || isHovered)
        ringLayer.borderColor = (isSelectedSwatch ? NSColor.white : NSColor.white.withAlphaComponent(0.55)).cgColor
        CATransaction.commit()
    }
}

/// Text chip button used by the sub-toolbar with the same hover / cursor / active feedback as icon buttons.
final class ToolbarTextButton: NSButton {
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isActiveToggle = false

    override var isEnabled: Bool {
        didSet {
            if !isEnabled { isHovered = false }
            window?.invalidateCursorRects(for: self)
            updateSurface()
        }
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

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard isEnabled else { return }
        isHovered = true
        updateSurface()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        updateSurface()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: ToolbarCursorPolicy.cursor(isEnabled: isEnabled).nsCursor)
    }

    func setActive(_ active: Bool) {
        isActiveToggle = active
        updateSurface()
    }

    func updateSurface() {
        wantsLayer = true
        let background: NSColor = if isActiveToggle {
            HUDStyle.selectedFill
        } else if isHovered, isEnabled {
            HUDStyle.hoverFill
        } else {
            HUDStyle.subtleFill
        }
        layer?.backgroundColor = background.cgColor
    }
}
