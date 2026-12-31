import AppKit

@MainActor
final class OpacitySlider: NSSlider {
    var onEditingEnded: (() -> Void)?
    private(set) var isTrackingPointer = false

    override var isEnabled: Bool {
        didSet { window?.invalidateCursorRects(for: self) }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isTrackingPointer = true
        NSCursor.closedHand.set()
        super.mouseDown(with: event)
        isTrackingPointer = false
        restoreCursorAfterTracking()
        onEditingEnded?()
    }

    private func restoreCursorAfterTracking() {
        guard let window else { return }
        let location = window.mouseLocationOutsideOfEventStream
        if let contentView = window.contentView as? ToolbarSubToolbarContentView {
            let point = contentView.convert(location, from: nil)
            contentView.cursorKind(at: point).nsCursor.set()
            return
        }
        let localPoint = convert(location, from: nil)
        let cursor = bounds.contains(localPoint)
            ? ToolbarCursorPolicy.cursor(isEnabled: isEnabled)
            : ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false)
        cursor.nsCursor.set()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: ToolbarCursorPolicy.cursor(isEnabled: isEnabled).nsCursor)
    }
}

extension ToolbarView {
    func setupOpacityControl() {
        configureOpacityControlSurface()
        configureOpacitySlider()
        let icon = makeOpacityIconView()
        configureOpacityValueLabel()
        let stack = NSStackView(views: [icon, opacitySlider, opacityValueLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        opacityControl.addSubview(stack)
        let widthConstraint = opacityControl.widthAnchor.constraint(equalToConstant: 118)
        widthConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        let heightConstraint = opacityControl.heightAnchor.constraint(equalToConstant: 28)
        heightConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: opacityControl.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: opacityControl.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: opacityControl.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: opacityControl.bottomAnchor, constant: -5),
            widthConstraint,
            heightConstraint,
            icon.widthAnchor.constraint(equalToConstant: 12),
            opacitySlider.widthAnchor.constraint(equalToConstant: 54),
            opacityValueLabel.widthAnchor.constraint(equalToConstant: 32)
        ])
        opacityControl.setContentCompressionResistancePriority(
            ToolbarLayoutMetrics.compressiblePriority,
            for: .horizontal
        )
        opacityControl.setContentCompressionResistancePriority(
            ToolbarLayoutMetrics.compressiblePriority,
            for: .vertical
        )
        updateOpacityControl()
    }

    private func configureOpacityControlSurface() {
        opacityControl.translatesAutoresizingMaskIntoConstraints = false
        opacityControl.wantsLayer = true
        opacityControl.layer?.backgroundColor = HUDStyle.subtleFill.cgColor
        opacityControl.layer?.cornerRadius = HUDStyle.Radius.small
        opacityControl.layer?.masksToBounds = true
        opacityControl.toolTip = L10n.tr("toolbar.opacity.tooltip")
    }

    private func configureOpacitySlider() {
        opacitySlider.isVertical = false
        opacitySlider.minValue = 10
        opacitySlider.maxValue = 100
        opacitySlider.isContinuous = true
        opacitySlider.controlSize = .small
        opacitySlider.target = self
        opacitySlider.action = #selector(opacitySliderChanged(_:))
        opacitySlider.setAccessibilityLabel(L10n.tr("toolbar.opacity.tooltip"))
        opacitySlider.onEditingEnded = { [weak self] in
            self?.onEndOpacityAdjustment?()
        }
        opacitySlider.translatesAutoresizingMaskIntoConstraints = false
    }

    private func makeOpacityIconView() -> NSImageView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        icon.contentTintColor = HUDStyle.secondaryText
        icon.translatesAutoresizingMaskIntoConstraints = false
        return icon
    }

    private func configureOpacityValueLabel() {
        opacityValueLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        opacityValueLabel.textColor = HUDStyle.primaryText
        opacityValueLabel.alignment = .right
        opacityValueLabel.translatesAutoresizingMaskIntoConstraints = false
    }

    @objc
    func opacitySliderChanged(_ sender: NSSlider) {
        let value = CGFloat(sender.doubleValue / 100)
        applyOpacityValue(value)
        if !opacitySlider.isTrackingPointer {
            onEndOpacityAdjustment?()
        }
    }

    func updateOpacityControl() {
        let clamped = AnnotationEditing.clampedOpacity(selectedOpacity)
        let title = "\(opacityPercent(clamped))%"
        opacitySlider.doubleValue = Double(clamped * 100)
        opacityValueLabel.stringValue = title
        opacitySlider.setAccessibilityValue(title)
    }

    func applyOpacityValue(_ value: CGFloat) {
        let clamped = AnnotationEditing.clampedOpacity(value)
        selectedOpacity = clamped
        onSelectOpacity?(clamped)
    }
}

private func opacityPercent(_ value: CGFloat) -> Int {
    Int((AnnotationEditing.clampedOpacity(value) * 100).rounded())
}
