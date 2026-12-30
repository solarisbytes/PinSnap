import AppKit

@MainActor
final class OpacitySlider: NSSlider {
    var onEditingEnded: (() -> Void)?
    private(set) var isTrackingPointer = false

    override func mouseDown(with event: NSEvent) {
        isTrackingPointer = true
        super.mouseDown(with: event)
        isTrackingPointer = false
        onEditingEnded?()
    }
}

@MainActor
final class OpacityPopoverController: NSViewController {
    let slider = OpacitySlider()
    let valueLabel = NSTextField(labelWithString: "100%")

    var onValueChanged: ((CGFloat) -> Void)?
    var onEditingEnded: (() -> Void)?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 56, height: 156))
        container.appearance = NSAppearance(named: .darkAqua)
        view = container
        preferredContentSize = NSSize(width: 56, height: 156)

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        valueLabel.textColor = .labelColor
        valueLabel.alignment = .center

        slider.isVertical = true
        slider.minValue = 10
        slider.maxValue = 100
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderChanged)
        slider.setAccessibilityLabel(L10n.tr("toolbar.opacity.tooltip"))
        slider.onEditingEnded = { [weak self] in self?.onEditingEnded?() }
        slider.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        icon.contentTintColor = HUDStyle.secondaryText

        let stack = NSStackView(views: [valueLabel, slider, icon])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -8),
            slider.widthAnchor.constraint(equalToConstant: 24),
            slider.heightAnchor.constraint(equalToConstant: 100)
        ])
        setValue(1.0)
    }

    func setValue(_ value: CGFloat) {
        let clamped = AnnotationEditing.clampedOpacity(value)
        slider.doubleValue = Double(clamped * 100)
        valueLabel.stringValue = "\(opacityPercent(clamped))%"
    }

    @objc
    private func sliderChanged() {
        let value = AnnotationEditing.clampedOpacity(CGFloat(slider.doubleValue / 100))
        valueLabel.stringValue = "\(opacityPercent(value))%"
        onValueChanged?(value)
        if !slider.isTrackingPointer {
            onEditingEnded?()
        }
    }
}

extension ToolbarView {
    func setupOpacityButton() {
        opacityButton.bezelStyle = .regularSquare
        opacityButton.isBordered = false
        opacityButton.wantsLayer = true
        opacityButton.alignment = .center
        opacityButton.layer?.backgroundColor = HUDStyle.subtleFill.cgColor
        opacityButton.layer?.cornerRadius = HUDStyle.Radius.small
        opacityButton.layer?.masksToBounds = true
        opacityButton.toolTip = L10n.tr("toolbar.opacity.tooltip")
        opacityButton.setAccessibilityLabel(L10n.tr("toolbar.opacity.tooltip"))
        opacityButton.target = self
        opacityButton.action = #selector(opacityButtonClicked(_:))
        opacityButton.translatesAutoresizingMaskIntoConstraints = false
        opacityButton.setContentCompressionResistancePriority(
            ToolbarLayoutMetrics.compressiblePriority,
            for: .horizontal
        )
        opacityButton.setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .vertical)
        let opacityWidth = opacityButton.widthAnchor.constraint(equalToConstant: 46)
        opacityWidth.priority = ToolbarLayoutMetrics.compressiblePriority
        let opacityHeight = opacityButton.heightAnchor.constraint(equalToConstant: 28)
        opacityHeight.priority = ToolbarLayoutMetrics.compressiblePriority
        NSLayoutConstraint.activate([opacityWidth, opacityHeight])
        setupOpacityPopover()
        updateOpacityButtonTitle()
    }

    private func setupOpacityPopover() {
        opacityPopover.delegate = self
        opacityPopover.behavior = .transient
        opacityPopover.animates = true
        opacityPopover.appearance = NSAppearance(named: .darkAqua)
        opacityPopover.contentViewController = opacityPopoverController
        opacityPopoverController.loadViewIfNeeded()
        opacityPopoverController.onValueChanged = { [weak self] value in
            self?.applyOpacityValue(value)
        }
        opacityPopoverController.onEditingEnded = { [weak self] in
            self?.onEndOpacityAdjustment?()
        }
    }

    func updateOpacityButtonTitle() {
        let clamped = AnnotationEditing.clampedOpacity(selectedOpacity)
        let title = "\(opacityPercent(clamped))%"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: HUDStyle.primaryText
        ]
        opacityButton.attributedTitle = NSAttributedString(string: title, attributes: attributes)
        opacityButton.setAccessibilityValue(title)
        opacityPopoverController.setValue(clamped)
    }

    @objc
    func opacityButtonClicked(_ sender: NSButton) {
        if opacityPopover.isShown {
            opacityPopover.performClose(nil)
            return
        }
        opacityPopoverController.setValue(selectedOpacity)
        opacityPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    func applyOpacityValue(_ value: CGFloat) {
        let clamped = AnnotationEditing.clampedOpacity(value)
        selectedOpacity = clamped
        onSelectOpacity?(clamped)
    }

    func popoverDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover, popover === opacityPopover else { return }
        onEndOpacityAdjustment?()
    }
}

private func opacityPercent(_ value: CGFloat) -> Int {
    Int((AnnotationEditing.clampedOpacity(value) * 100).rounded())
}
