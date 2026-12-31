import AppKit

enum ToolbarMode: Equatable, Sendable {
    case capture
    case pinAnnotation
}

enum ToolbarLayoutMetrics {
    static let mainBarInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
    static let subToolbarInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    static let subToolbarRowSpacing: CGFloat = 6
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

    override var isEnabled: Bool {
        didSet { window?.invalidateCursorRects(for: self) }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false).nsCursor)
        guard isEnabled else { return }
        for index in 0 ..< segmentCount {
            let rect = segmentFrame(for: index)
            guard !rect.isEmpty else { continue }
            addCursorRect(rect, cursor: ToolbarCursorPolicy.cursor(isEnabled: isEnabled(forSegment: index)).nsCursor)
        }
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
        HUDCardStyle.applyCapsuleSurface(
            to: container,
            cornerRadius: cornerRadius,
            shadowOpacity: 0.28,
            shadowRadius: 12,
            shadowOffsetY: -4
        )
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
        return CGSize(
            width: stackView.fittingSize.width + mainInsets.left + mainInsets.right,
            height: stackView.fittingSize.height + mainInsets.top + mainInsets.bottom
        )
    }

    func containsToolbarPoint(_ point: NSPoint) -> Bool {
        guard !mainBarContainer.isHiddenOrHasHiddenAncestor else { return false }
        return convert(mainBarContainer.bounds, from: mainBarContainer).contains(point)
    }

    func hideTransientOverlaysForInteraction() {
        tooltipController.hide()
        SharedColorPanelCoordinator.shared.dismissIfOwned(by: self)
        resetHoverStates()
    }

    func dismissTransientUI() {
        hideTransientOverlaysForInteraction()
        dismissSubToolbar()
    }

    func resetHoverStates() {
        for button in trackedButtons {
            button.resetHoverState()
        }
    }
}
