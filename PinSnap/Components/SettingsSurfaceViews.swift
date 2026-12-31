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

/// Flipped, auto-laid-out container for grouped settings cards that updates border color on appearance changes.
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
        layer?.masksToBounds = false
        updateAppearanceColors()

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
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
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.92).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        }
    }

    /// Adds a row view with an automatic hairline divider between consecutive rows.
    func addRow(
        _ view: NSView,
        insetLeading: CGFloat = SettingsDesignSystem.cardHorizontalPadding,
        insetTrailing: CGFloat = SettingsDesignSystem.cardHorizontalPadding,
        insetVertical: CGFloat = SettingsDesignSystem.cardVerticalPadding
    ) {
        if rowCount > 0 {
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
    }

    /// Adds a view that manages its own internal padding/dividers directly to the card.
    func addRawContent(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        rowCount += 1
    }
}

/// Compact rounded status indicator with a colored dot and label text.
@MainActor
final class SettingsStatusPillView: NSView {
    private let dotView = NSView()
    private let label = NSTextField(labelWithString: "")

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    var dotColor: NSColor = .tertiaryLabelColor {
        didSet { updateColors() }
    }

    init(text: String = "", dotColor: NSColor = .tertiaryLabelColor) {
        self.dotColor = dotColor
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 0.5

        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 3.5

        label.stringValue = text
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(dotView)
        addSubview(label)
        NSLayoutConstraint.activate([
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 7),
            dotView.heightAnchor.constraint(equalToConstant: 7),
            label.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dotView.layer?.backgroundColor = dotColor.cgColor
            layer?.backgroundColor = dotColor.withAlphaComponent(0.10).cgColor
            layer?.borderColor = dotColor.withAlphaComponent(0.28).cgColor
        }
    }
}
