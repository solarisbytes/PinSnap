import AppKit

/// Shared layout metrics and primitives for the Settings window.
@MainActor
enum SettingsDesignSystem {
    static let sidebarWidth: CGFloat = 212
    static let cardCornerRadius: CGFloat = 10
    static let cardHorizontalPadding: CGFloat = 16
    static let cardVerticalPadding: CGFloat = 10
    static let rowSeparatorLeadingInset: CGFloat = 16
    static let sectionSpacing: CGFloat = 22
    static let contentMaxWidth: CGFloat = 496
    static let contentHorizontalInset: CGFloat = 32
    static let contentTopInset: CGFloat = 4
    static let contentBottomInset: CGFloat = 38

    static func makeHairlineDivider() -> NSView {
        let view = SettingsThemedView(
            backgroundColor: { NSColor.separatorColor.withAlphaComponent(0.45) }
        )
        view.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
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
        spacing: CGFloat = SettingsDesignSystem.sectionSpacing
    ) -> ScrollableForm {
        let stack = makeStack(spacing: spacing)
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let documentView = FlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        scrollView.documentView = documentView

        let maxWidth = stack.widthAnchor.constraint(equalToConstant: SettingsDesignSystem.contentMaxWidth)
        maxWidth.priority = .defaultHigh
        let fillWidth = stack.widthAnchor.constraint(
            equalTo: documentView.widthAnchor,
            constant: -SettingsDesignSystem.contentHorizontalInset * 2
        )
        fillWidth.priority = .defaultLow

        NSLayoutConstraint.activate([
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            stack.topAnchor.constraint(
                equalTo: documentView.topAnchor,
                constant: SettingsDesignSystem.contentTopInset
            ),
            stack.bottomAnchor.constraint(
                equalTo: documentView.bottomAnchor,
                constant: -SettingsDesignSystem.contentBottomInset
            ),
            stack.centerXAnchor.constraint(equalTo: documentView.centerXAnchor),
            stack.leadingAnchor.constraint(
                greaterThanOrEqualTo: documentView.leadingAnchor,
                constant: SettingsDesignSystem.contentHorizontalInset
            ),
            stack.trailingAnchor.constraint(
                lessThanOrEqualTo: documentView.trailingAnchor,
                constant: -SettingsDesignSystem.contentHorizontalInset
            ),
            maxWidth,
            fillWidth
        ])
        return ScrollableForm(scrollView: scrollView, stack: stack)
    }

    static func installScrollableForm(_ form: ScrollableForm, in container: NSView) {
        container.addSubview(form.scrollView)
        NSLayoutConstraint.activate([
            form.scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            form.scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            form.scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            form.scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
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

    static func sectionHeader(_ title: String) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor),
            label.topAnchor.constraint(equalTo: container.topAnchor),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    static func makeSection(title: String, card: SettingsCardView) -> NSStackView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 7
        section.translatesAutoresizingMaskIntoConstraints = false

        addFullWidth(sectionHeader(title), to: section)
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
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(titleLabel)

        if let subtitle, !subtitle.isEmpty {
            let subLabel = NSTextField(wrappingLabelWithString: subtitle)
            subLabel.font = .systemFont(ofSize: 11.5)
            subLabel.textColor = .secondaryLabelColor
            subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textStack.addArrangedSubview(subLabel)
        }
        return textStack
    }

    static func makeRow(textContent: NSView, trailing: NSView) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        textContent.translatesAutoresizingMaskIntoConstraints = false
        trailing.translatesAutoresizingMaskIntoConstraints = false
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)

        row.addSubview(textContent)
        row.addSubview(trailing)
        NSLayoutConstraint.activate([
            textContent.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            textContent.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            textContent.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
            textContent.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textContent.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -16),

            trailing.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            trailing.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            trailing.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            trailing.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor)
        ])
        return row
    }

    /// Standard two-column settings row: left title (+ optional subtitle), right trailing control.
    static func makeSettingRow(
        title: String,
        subtitle: String? = nil,
        trailing: NSView
    ) -> NSView {
        let textStack = makeTitleSubtitle(title: title, subtitle: subtitle)
        if trailing is NSSwitch { trailing.setAccessibilityLabel(title) }
        return makeRow(textContent: textStack, trailing: trailing)
    }

    static func makeSwitch(target: AnyObject? = nil, action: Selector? = nil) -> NSSwitch {
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.target = target
        toggle.action = action
        toggle.translatesAutoresizingMaskIntoConstraints = false
        return toggle
    }

    static func makeLinkButton(title: String, target: AnyObject?, action: Selector?) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.linkColor
            ]
        )
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setAccessibilityLabel(title)
        return button
    }

    static func makeValueLabel(_ text: String = "") -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func makeSectionDescription(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11.5)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }
}
