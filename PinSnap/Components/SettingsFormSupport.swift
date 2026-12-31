import AppKit

/// Adaptive Liquid Glass (macOS 26+) / NSVisualEffectView (macOS 14–15) chrome and grouped card primitives
/// used by the Settings window. Content cards remain semantic and opaque for high readability.
@MainActor
enum SettingsDesignSystem {
    static let sidebarWidth: CGFloat = 196
    static let cardCornerRadius: CGFloat = 10
    static let cardHorizontalPadding: CGFloat = 14
    static let cardVerticalPadding: CGFloat = 11
    static let rowSeparatorLeadingInset: CGFloat = 14
    static let sectionSpacing: CGFloat = 18

    /// Adaptive frosted glass surface for navigation chrome (sidebar).
    /// Uses native `NSGlassEffectView` on macOS 26+ (mounting children via `contentView`) and
    /// falls back to `NSVisualEffectView(.sidebar)` on macOS 14–15.
    static func makeSidebarSurfaceView() -> (surface: NSView, contentContainer: NSView) {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.translatesAutoresizingMaskIntoConstraints = false
            let container = NSView()
            container.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView = container
            return (glass, container)
        }
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.translatesAutoresizingMaskIntoConstraints = false
        return (effect, effect)
    }

    static func makeHairlineDivider(orientation: NSUserInterfaceLayoutOrientation = .horizontal) -> NSView {
        let view = SettingsThemedView(
            backgroundColor: { NSColor.separatorColor.withAlphaComponent(0.55) }
        )
        if orientation == .horizontal {
            view.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        } else {
            view.widthAnchor.constraint(equalToConstant: 0.5).isActive = true
        }
        return view
    }
}

@MainActor
enum SettingsFormSupport {
    struct ScrollableForm {
        let scrollView: NSScrollView
        let stack: NSStackView
    }

    private final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    static func makeScrollableForm(
        spacing: CGFloat = 14,
        inset: CGFloat = 18,
        borderType: NSBorderType = .noBorder,
        autohidesScrollers: Bool = true,
        drawsBackground: Bool = false
    ) -> ScrollableForm {
        let stack = makeStack(spacing: spacing)
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = autohidesScrollers
        scrollView.drawsBackground = drawsBackground
        scrollView.borderType = borderType

        let documentView = FlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        scrollView.documentView = documentView
        NSLayoutConstraint.activate([
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -inset)
        ])
        return ScrollableForm(scrollView: scrollView, stack: stack)
    }

    static func makeFormStack(
        in container: NSView,
        spacing: CGFloat = 14,
        inset: CGFloat = 18,
        scrollable: Bool = false
    ) -> NSStackView {
        if scrollable {
            let form = makeScrollableForm(spacing: spacing, inset: inset)
            container.addSubview(form.scrollView)
            NSLayoutConstraint.activate([
                form.scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                form.scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                form.scrollView.topAnchor.constraint(equalTo: container.topAnchor),
                form.scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
            return form.stack
        }

        let stack = makeStack(spacing: spacing)
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: inset)
        ])
        return stack
    }

    private static func makeStack(spacing: CGFloat) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    static func addFullWidth(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    static func sectionHeader(_ title: String, symbol: String? = nil) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 0, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let icon = NSImageView(image: img)
            icon.contentTintColor = .secondaryLabelColor
            icon.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
            icon.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(icon)
        }
        stack.addArrangedSubview(label)
        return stack
    }

    static func makeSection(title: String, symbol: String? = nil, card: SettingsCardView) -> NSStackView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 6
        section.translatesAutoresizingMaskIntoConstraints = false

        let header = sectionHeader(title, symbol: symbol)
        section.addArrangedSubview(header)
        addFullWidth(card, to: section)
        return section
    }

    static func makeTitleSubtitle(title: String, subtitle: String? = nil) -> NSStackView {
        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(titleLabel)

        if let subtitle, !subtitle.isEmpty {
            let subLabel = NSTextField(wrappingLabelWithString: subtitle)
            subLabel.font = .systemFont(ofSize: 11)
            subLabel.textColor = .secondaryLabelColor
            subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textStack.addArrangedSubview(subLabel)
        }
        return textStack
    }

    static func cleanLabelTitle(_ title: String) -> String {
        title.trimmingCharacters(in: CharacterSet(charactersIn: ":\u{FF1A}"))
    }

    /// Standard two-column settings row: left title (+ optional subtitle), right trailing control.
    static func makeSettingRow(
        title: String,
        subtitle: String? = nil,
        trailing: NSView
    ) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let cleanTitle = cleanLabelTitle(title)
        let textStack = makeTitleSubtitle(title: cleanTitle, subtitle: subtitle)
        trailing.translatesAutoresizingMaskIntoConstraints = false
        if trailing is NSSwitch { trailing.setAccessibilityLabel(cleanTitle) }
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)

        row.addSubview(textStack)
        row.addSubview(trailing)
        NSLayoutConstraint.activate([
            textStack.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            textStack.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
            textStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -16),

            trailing.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            trailing.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            trailing.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            trailing.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor)
        ])
        return row
    }

    static func makeSwitch(target: AnyObject? = nil, action: Selector? = nil) -> NSSwitch {
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.target = target
        toggle.action = action
        toggle.translatesAutoresizingMaskIntoConstraints = false
        return toggle
    }

    static func popUpRow(_ labelText: String, popUp: NSPopUpButton) -> NSStackView {
        fieldRow(labelText, view: popUp)
    }

    static func fieldRow(_ labelText: String, view: NSView) -> NSStackView {
        UIComponentFactory.labeledRow(labelText, control: view, labelWeight: .medium, spacer: false)
    }
}
