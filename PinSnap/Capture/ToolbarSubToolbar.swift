import AppKit

/// Contextual secondary toolbar content presented for a grouped tool, a single tool, or the "more" actions.
enum ToolbarSubToolbarPresentation: Equatable, Sendable {
    case group(ToolbarToolGroup)
    case tool(AnnotationTool)
    case more
}

/// Pure placement rules for the floating sub-toolbar. It prefers the area below the main toolbar, flips above when
/// there is not enough room, and clamps the whole capsule inside the current screen's visible frame.
enum ToolbarSubToolbarPlacement {
    static let gap: CGFloat = 8
    static let margin: CGFloat = 6

    static func preferredFrame(
        size: CGSize,
        anchor: CGRect,
        in bounds: CGRect,
        gap: CGFloat = gap,
        margin: CGFloat = margin
    ) -> CGRect {
        FloatingPlacement.frameBelowOrAbove(
            size: size,
            anchor: anchor,
            in: bounds,
            gap: gap,
            margin: margin,
            alignment: .start,
            preferBelow: true,
            clampsSize: true
        )
    }
}

/// Capsule content for the floating sub-toolbar. The variant row, style row, and "more" row are supplied by
/// `ToolbarView`; hidden rows are detached by the stack so the capsule sizes to its actual content.
@MainActor
final class ToolbarSubToolbarContentView: NSView {
    private static let minimumVisibleAlpha: CGFloat = 0.001
    let rowsStack = NSStackView()
    private var cursorTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .darkAqua)
        translatesAutoresizingMaskIntoConstraints = true
        HUDCardStyle.applyCapsuleSurface(
            to: self,
            cornerRadius: HUDStyle.Radius.large,
            shadowOpacity: 0,
            shadowRadius: 0,
            shadowOffsetY: 0
        )
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = ToolbarLayoutMetrics.subToolbarRowSpacing
        rowsStack.detachesHiddenViews = true
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowsStack)
        let insets = ToolbarLayoutMetrics.subToolbarInsets
        NSLayoutConstraint.activate([
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            rowsStack.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var fittingSize: NSSize {
        let insets = ToolbarLayoutMetrics.subToolbarInsets
        let rows = rowsStack.fittingSize
        return NSSize(
            width: ceil(rows.width + insets.left + insets.right),
            height: ceil(rows.height + insets.top + insets.bottom)
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateCursor(from: event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateCursor(from: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(from: event)
    }

    private func updateCursor(from event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        cursorKind(at: point).nsCursor.set()
    }

    func cursorKind(at point: CGPoint) -> CanvasCursorKind {
        guard bounds.contains(point), let target = deepestVisibleView(at: point, in: self) else {
            return ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false)
        }
        return Self.cursorKind(for: target, pointInSelf: point, root: self)
    }

    private func deepestVisibleView(at point: CGPoint, in container: NSView) -> NSView? {
        for subview in container.subviews.reversed() {
            guard !subview.isHidden, subview.alphaValue > Self.minimumVisibleAlpha else { continue }
            let localPoint = subview.convert(point, from: container)
            guard subview.bounds.contains(localPoint) else { continue }
            if let nested = deepestVisibleView(at: localPoint, in: subview) {
                return nested
            }
            return subview
        }
        return container
    }

    private static func cursorKind(
        for target: NSView,
        pointInSelf: CGPoint,
        root: NSView
    ) -> CanvasCursorKind {
        var current: NSView? = target
        while let view = current, view !== root {
            if let slider = view as? OpacitySlider {
                return slider.isEnabled && slider.isTrackingPointer
                    ? .closedHand
                    : ToolbarCursorPolicy.cursor(isEnabled: slider.isEnabled)
            }
            if let segment = view as? ToolbarOptionSegmentedControl {
                return segmentCursorKind(for: segment, pointInSelf: pointInSelf, root: root)
            }
            if let button = view as? NSButton {
                return ToolbarCursorPolicy.cursor(isEnabled: button.isEnabled)
            }
            current = view.superview
        }
        return ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false)
    }

    private static func segmentCursorKind(
        for segment: ToolbarOptionSegmentedControl,
        pointInSelf: CGPoint,
        root: NSView
    ) -> CanvasCursorKind {
        guard segment.isEnabled else {
            return ToolbarCursorPolicy.cursor(isEnabled: false)
        }
        let localPoint = segment.convert(pointInSelf, from: root)
        guard let index = (0 ..< segment.segmentCount).first(where: {
            segment.segmentFrame(for: $0).contains(localPoint)
        }) else {
            return ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false)
        }
        return ToolbarCursorPolicy.cursor(isEnabled: segment.isEnabled(forSegment: index))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: ToolbarCursorPolicy.cursor(isEnabled: true, isClickableControl: false).nsCursor)
    }
}

/// Non-activating floating panel owned by `ToolbarView`. It never becomes key/main and sits above the overlay window
/// hosting the main toolbar.
@MainActor
final class ToolbarSubToolbarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        FloatingWindowSupport.configureTransparentBorderlessPanel(
            self,
            level: .floating,
            hasShadow: true
        )
        acceptsMouseMovedEvents = true
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
    }
}
