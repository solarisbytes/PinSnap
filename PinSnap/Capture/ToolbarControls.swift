import AppKit

enum ToolbarMode: Equatable, Sendable {
    case capture
    case pinAnnotation
}

enum ToolbarLayoutMetrics {
    static let mainBarInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
    static let optionsInsets = NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9)
    static let capsuleSpacing: CGFloat = 8
    /// Below 500 so AppKit's NSWindow minimum-size solver does not turn preferred stack sizes into hard minimums.
    static let compressiblePriority = NSLayoutConstraint.Priority(rawValue: 499)
}

/// Fixed-size host for an icon button. NSButton's regularSquare cell imposes a 34pt stack height even with explicit
/// constraints; sizing a plain container in NSStackView and laying out the button inside keeps the slot exact.
@MainActor
final class ToolbarButtonSlotView: NSView {
    private let button: NSButton

    init(button: NSButton, size: CGSize) {
        self.button = button
        super.init(frame: CGRect(origin: .zero, size: size))
        translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = true
        button.autoresizingMask = [.width, .height]
        button.frame = bounds
        addSubview(button)
        let widthConstraint = widthAnchor.constraint(equalToConstant: size.width)
        widthConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        let heightConstraint = heightAnchor.constraint(equalToConstant: size.height)
        heightConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
        NSLayoutConstraint.activate([widthConstraint, heightConstraint])
        isHidden = button.isHidden
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        button.frame = bounds
    }
}

/// Native segmented control with a fixed layout width and a geometry helper for compressed segments.
/// Drawing is left to AppKit so the control matches the system appearance.
@MainActor
final class ToolbarOptionSegmentedControl: NSSegmentedControl {
    private var groupWidthConstraint: NSLayoutConstraint?
    private var groupHeightConstraint: NSLayoutConstraint?
    private let groupGap: CGFloat = 2
    private let groupPadding: CGFloat = 2

    override var intrinsicContentSize: NSSize {
        NSSize(width: preferredGroupWidth, height: 30)
    }

    func refreshLayout() {
        setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .horizontal)
        setContentCompressionResistancePriority(ToolbarLayoutMetrics.compressiblePriority, for: .vertical)
        if groupWidthConstraint == nil {
            let widthConstraint = widthAnchor.constraint(equalToConstant: preferredGroupWidth)
            widthConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
            widthConstraint.isActive = true
            groupWidthConstraint = widthConstraint
        } else {
            groupWidthConstraint?.constant = preferredGroupWidth
        }
        if groupHeightConstraint == nil {
            let heightConstraint = heightAnchor.constraint(equalToConstant: 30)
            heightConstraint.priority = ToolbarLayoutMetrics.compressiblePriority
            heightConstraint.isActive = true
            groupHeightConstraint = heightConstraint
        }
        invalidateIntrinsicContentSize()
    }

    private var preferredGroupWidth: CGFloat {
        guard segmentCount > 0 else { return 0 }
        let itemWidths = (0 ..< segmentCount).map { CGFloat(max(0, width(forSegment: $0))) }
        return ceil(itemWidths.reduce(0, +)) + CGFloat(segmentCount - 1) * groupGap + groupPadding * 2
    }

    func segmentFrame(for index: Int) -> NSRect {
        guard segmentCount > 0, index >= 0, index < segmentCount else { return .zero }
        let scale = preferredGroupWidth > 0 ? bounds.width / preferredGroupWidth : 1
        let scaledPadding = groupPadding * scale
        let scaledGap = groupGap * scale
        let verticalInset = min(groupPadding, max(0, bounds.height - 2))
        var originX = scaledPadding
        for previous in 0 ..< index {
            let previousWidth = max(0, CGFloat(width(forSegment: previous))) * scale
            originX += previousWidth + scaledGap
        }
        let itemWidth = max(0, CGFloat(width(forSegment: index))) * scale
        return NSRect(
            x: originX,
            y: verticalInset,
            width: itemWidth,
            height: max(0, bounds.height - verticalInset * 2)
        )
    }
}

extension ToolbarView {
    func configureCapsuleContainer(_ container: NSView, cornerRadius: CGFloat) {
        container.wantsLayer = true
        container.layer?.cornerRadius = cornerRadius
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = HUDStyle.border.cgColor
        container.layer?.shadowColor = HUDStyle.shadowColor
        container.layer?.shadowOpacity = 0.28
        container.layer?.shadowRadius = 12
        container.layer?.shadowOffset = CGSize(width: 0, height: -4)
        container.layer?.masksToBounds = false

        let blurView = NSVisualEffectView()
        blurView.material = .hudWindow
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.wantsLayer = true
        blurView.layer?.cornerRadius = cornerRadius
        blurView.layer?.masksToBounds = true
        let tintView = NSView()
        tintView.wantsLayer = true
        tintView.layer?.backgroundColor = HUDStyle.surfaceStrong.withAlphaComponent(0.72).cgColor
        tintView.layer?.cornerRadius = cornerRadius
        for subview in [blurView, tintView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                subview.topAnchor.constraint(equalTo: container.topAnchor),
                subview.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
    }

    func pinStack(_ stack: NSStackView, to container: NSView, insets: NSEdgeInsets) {
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom)
        ])
    }

    override var fittingSize: NSSize {
        let mainInsets = ToolbarLayoutMetrics.mainBarInsets
        let optionInsets = ToolbarLayoutMetrics.optionsInsets
        let mainSize = CGSize(
            width: stackView.fittingSize.width + mainInsets.left + mainInsets.right,
            height: stackView.fittingSize.height + mainInsets.top + mainInsets.bottom
        )
        guard !optionsContainer.isHidden else { return mainSize }
        let optionsSize = CGSize(
            width: optionsStack.fittingSize.width + optionInsets.left + optionInsets.right,
            height: optionsStack.fittingSize.height + optionInsets.top + optionInsets.bottom
        )
        return CGSize(
            width: max(mainSize.width, optionsSize.width),
            height: mainSize.height + ToolbarLayoutMetrics.capsuleSpacing + optionsSize.height
        )
    }

    func containsToolbarPoint(_ point: NSPoint) -> Bool {
        for container in [optionsContainer, mainBarContainer] where !container.isHiddenOrHasHiddenAncestor {
            if convert(container.bounds, from: container).contains(point) { return true }
        }
        return false
    }

    func dismissTransientUI() {
        tooltipController.hide()
        if opacityPopover.isShown { opacityPopover.performClose(nil) }
        resetHoverStates()
    }

    func resetHoverStates() {
        for button in trackedButtons {
            button.resetHoverState()
        }
    }
}
