import AppKit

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
        spacing: CGFloat = 12,
        inset: CGFloat = 18,
        borderType: NSBorderType = .noBorder,
        autohidesScrollers: Bool = false,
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
        spacing: CGFloat = 12,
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

    static func popUpRow(_ labelText: String, popUp: NSPopUpButton) -> NSStackView {
        fieldRow(labelText, view: popUp)
    }

    static func fieldRow(_ labelText: String, view: NSView) -> NSStackView {
        let row = NSStackView(views: [UIComponentFactory.label(labelText), view])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }
}
