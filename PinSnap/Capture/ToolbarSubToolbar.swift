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
    let rowsStack = NSStackView()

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
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
    }
}
