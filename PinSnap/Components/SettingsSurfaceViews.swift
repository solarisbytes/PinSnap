import AppKit

/// Appearance-reactive `NSView` that re-resolves dynamic `NSColor` background/border colors on theme changes.
@MainActor
final class SettingsThemedView: NSView {
    private let backgroundColorProvider: (() -> NSColor)?
    private let borderColorProvider: (() -> NSColor)?

    init(
        cornerRadius: CGFloat = 0,
        borderWidth: CGFloat = 0,
        backgroundColor: (() -> NSColor)? = nil,
        borderColor: (() -> NSColor)? = nil
    ) {
        backgroundColorProvider = backgroundColor
        borderColorProvider = borderColor
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = borderWidth
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let bg = backgroundColorProvider { layer?.backgroundColor = bg().cgColor }
            if let border = borderColorProvider { layer?.borderColor = border().cgColor }
        }
    }
}

/// Handle for a card row so callers can hide/show the row together with its top divider.
@MainActor
final class SettingsCardRow {
    private let rowView: NSView
    private let dividerView: NSView?

    init(rowView: NSView, dividerView: NSView?) {
        self.rowView = rowView
        self.dividerView = dividerView
    }

    var isHidden: Bool {
        get { rowView.isHidden }
        set {
            rowView.isHidden = newValue
            dividerView?.isHidden = newValue
        }
    }
}

/// Flipped, auto-laid-out container for grouped settings cards that updates colors on appearance changes.
@MainActor
final class SettingsCardView: NSView {
    private let rowsStack = NSStackView()
    private var rowCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = SettingsDesignSystem.cardCornerRadius
        layer?.borderWidth = 0.5
        layer?.masksToBounds = true
        updateAppearanceColors()

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
        rowsStack.detachesHiddenViews = true
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowsStack)

        NSLayoutConstraint.activate([
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowsStack.topAnchor.constraint(equalTo: topAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
    }

    private func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        }
    }

    /// Adds a row view with an automatic hairline divider between consecutive rows.
    @discardableResult
    func addRow(
        _ view: NSView,
        insetLeading: CGFloat = SettingsDesignSystem.cardHorizontalPadding,
        insetTrailing: CGFloat = SettingsDesignSystem.cardHorizontalPadding,
        insetVertical: CGFloat = SettingsDesignSystem.cardVerticalPadding
    ) -> SettingsCardRow {
        let dividerWrapper = makeDividerWrapperIfNeeded()
        if let dividerWrapper {
            rowsStack.addArrangedSubview(dividerWrapper)
            dividerWrapper.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }

        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        view.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: insetLeading),
            view.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -insetTrailing),
            view.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: insetVertical),
            view.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -insetVertical)
        ])
        rowsStack.addArrangedSubview(wrapper)
        wrapper.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        rowCount += 1
        return SettingsCardRow(rowView: wrapper, dividerView: dividerWrapper)
    }

    func resetRows() {
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowCount = 0
    }

    private func makeDividerWrapperIfNeeded() -> NSView? {
        guard rowCount > 0 else { return nil }
        let dividerWrapper = NSView()
        dividerWrapper.translatesAutoresizingMaskIntoConstraints = false
        let line = SettingsDesignSystem.makeHairlineDivider()
        dividerWrapper.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(
                equalTo: dividerWrapper.leadingAnchor,
                constant: SettingsDesignSystem.rowSeparatorLeadingInset
            ),
            line.trailingAnchor.constraint(equalTo: dividerWrapper.trailingAnchor),
            line.topAnchor.constraint(equalTo: dividerWrapper.topAnchor),
            line.bottomAnchor.constraint(equalTo: dividerWrapper.bottomAnchor)
        ])
        return dividerWrapper
    }
}

/// Small appearance-reactive status dot used by the MCP status row.
@MainActor
final class SettingsStatusDotView: NSView {
    var dotColor: NSColor = .tertiaryLabelColor {
        didSet { updateColor() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 3.5
        updateColor()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = dotColor.cgColor
        }
    }
}
