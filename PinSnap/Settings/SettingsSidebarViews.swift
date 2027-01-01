import AppKit
import QuartzCore

@MainActor
enum SettingsSidebarMetrics {
    static let rowHeight: CGFloat = 32
    static let rowSpacing: CGFloat = 2
    static let pillVerticalInset: CGFloat = 1

    static var pillHorizontalInset: CGFloat {
        if #available(macOS 26.0, *) { return 8 }
        return 10
    }

    static func pillCornerRadius(forHeight height: CGFloat) -> CGFloat {
        if #available(macOS 26.0, *) { return height / 2 }
        return 8
    }

    static func pillRect(for rowRect: NSRect) -> NSRect {
        rowRect.insetBy(dx: pillHorizontalInset, dy: pillVerticalInset)
    }
}

@MainActor
final class SettingsSidebarRowView: NSTableRowView {
    private let hoverLayer = CALayer()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    var onPressSelectedRow: (() -> Void)?

    var isSelectedState = false {
        didSet {
            guard oldValue != isSelectedState else { return }
            updateHoverVisibility(animated: false)
        }
    }

    var isHoverHighlightVisible: Bool {
        hoverLayer.opacity > 0
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        hoverLayer.opacity = 0
        layer?.addSublayer(hoverLayer)
        updateHoverColor()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private var primaryCellView: NSView? {
        numberOfColumns > 0 ? view(atColumn: 0) as? NSView : nil
    }

    override func prepareForReuse() {
        let cell = primaryCellView
        super.prepareForReuse()
        isHovered = false
        isPressed = false
        isSelectedState = false
        onPressSelectedRow = nil
        hoverLayer.removeAllAnimations()
        SettingsAnimation.withoutImplicitActions {
            hoverLayer.opacity = 0
            hoverLayer.transform = CATransform3DIdentity
            cell?.layer?.removeAnimation(forKey: "rowPressScale")
            cell?.layer?.transform = CATransform3DIdentity
        }
        updateHoverColor()
    }

    override func layout() {
        super.layout()
        SettingsAnimation.withoutImplicitActions {
            let pill = SettingsSidebarMetrics.pillRect(for: bounds)
            hoverLayer.frame = pill
            hoverLayer.cornerRadius = SettingsSidebarMetrics.pillCornerRadius(forHeight: pill.height)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHoverColor()
    }

    override func drawSelection(in _: NSRect) {}
    override func drawBackground(in _: NSRect) {}
    override func drawSeparator(in _: NSRect) {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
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
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setPressed(false)
        setHovered(false)
    }

    override func mouseDown(with event: NSEvent) {
        if isSelectedState {
            onPressSelectedRow?()
        } else {
            setPressed(true)
        }
        super.mouseDown(with: event)
        setPressed(false)
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateHoverVisibility(animated: true)
    }

    private func updateHoverColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let base = SettingsPalette.resolved(SettingsPalette.hover, appearance: effectiveAppearance)
            let resolved = isPressed ? base.withAlphaComponent(min(1, base.alphaComponent * 1.65)) : base
            hoverLayer.backgroundColor = resolved.cgColor
        }
    }

    private func setPressed(_ pressed: Bool) {
        guard isPressed != pressed else { return }
        isPressed = pressed
        updateHoverColor()
        animateContentPress(pressed)
    }

    private func animateContentPress(_ pressed: Bool) {
        guard !SettingsAnimation.reduceMotion,
              let cell = primaryCellView,
              let cellLayer = cell.layer else { return }
        let target = pressed
            ? SettingsAnimation.centeredTransform(scaleX: 0.975, scaleY: 0.975, in: cell.bounds)
            : CATransform3DIdentity
        let current = cellLayer.presentation()?.transform ?? cellLayer.transform
        SettingsAnimation.withoutImplicitActions {
            cellLayer.transform = target
        }
        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: current)
        anim.toValue = NSValue(caTransform3D: target)
        anim.duration = pressed ? 0.08 : 0.16
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        cellLayer.add(anim, forKey: "rowPressScale")
    }

    private func updateHoverVisibility(animated: Bool) {
        let shouldShow = isHovered && !isSelectedState
        let target: Float = shouldShow ? 1 : 0
        let old = hoverLayer.opacity
        SettingsAnimation.withoutImplicitActions {
            hoverLayer.opacity = target
        }
        guard animated, !SettingsAnimation.reduceMotion, old != target else {
            hoverLayer.removeAnimation(forKey: "hoverFade")
            hoverLayer.removeAnimation(forKey: "hoverScale")
            return
        }
        let from = hoverLayer.animation(forKey: "hoverFade") != nil
            ? (hoverLayer.presentation()?.opacity ?? old)
            : old
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = target
        fade.duration = shouldShow ? 0.12 : 0.16
        fade.timingFunction = CAMediaTimingFunction(name: shouldShow ? .easeOut : .easeInEaseOut)
        hoverLayer.add(fade, forKey: "hoverFade")

        if shouldShow, hoverLayer.bounds.width > 1 {
            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = NSValue(caTransform3D: SettingsAnimation.centeredTransform(
                scaleX: 0.985,
                scaleY: 0.96,
                in: hoverLayer.bounds
            ))
            scale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            scale.duration = 0.14
            scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
            hoverLayer.add(scale, forKey: "hoverScale")
        }
    }
}

@MainActor
final class SettingsSidebarCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var wasSelected = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.wantsLayer = true
        iconView.imageScaling = .scaleProportionallyDown

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = SettingsPalette.label

        addSubview(iconView)
        addSubview(titleLabel)
        imageView = iconView
        textField = titleLabel
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 17),
            iconView.heightAnchor.constraint(equalToConstant: 17),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        wasSelected = false
        layer?.removeAnimation(forKey: "rowPressScale")
        layer?.transform = CATransform3DIdentity
        iconView.layer?.removeAnimation(forKey: "iconSelectionPop")
        iconView.layer?.transform = CATransform3DIdentity
    }

    func configure(tab: SettingsTab, selected: Bool, animated: Bool) {
        let becameSelected = selected && !wasSelected
        wasSelected = selected
        let title = tab.title
        iconView.image = SettingsIconFactory.icon(for: tab)
        iconView.contentTintColor = selected ? SettingsPalette.accent : SettingsPalette.secondary
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .regular)
        titleLabel.textColor = SettingsPalette.label
        setAccessibilityLabel(title)
        if animated, becameSelected {
            animateIconSelectionPop()
        }
    }

    private func animateIconSelectionPop() {
        guard !SettingsAnimation.reduceMotion,
              let iconLayer = iconView.layer,
              iconView.bounds.width > 1 else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform")
        anim.values = [
            NSValue(caTransform3D: CATransform3DIdentity),
            NSValue(caTransform3D: SettingsAnimation.centeredTransform(
                scaleX: 1.13,
                scaleY: 1.13,
                in: iconView.bounds
            )),
            NSValue(caTransform3D: CATransform3DIdentity)
        ]
        anim.keyTimes = [0, 0.42, 1]
        anim.timingFunctions = [
            CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1),
            CAMediaTimingFunction(name: .easeOut)
        ]
        anim.duration = 0.26
        iconLayer.add(anim, forKey: "iconSelectionPop")
    }
}
