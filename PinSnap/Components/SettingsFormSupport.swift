import AppKit

@MainActor
enum SettingsFormSupport {
    static func makeFormStack(
        in container: NSView,
        spacing: CGFloat = 12,
        inset: CGFloat = 18,
        scrollable: Bool = false
    ) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        if scrollable {
            let scrollView = NSScrollView()
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = false
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            let documentView = NSView()
            documentView.translatesAutoresizingMaskIntoConstraints = false
            documentView.addSubview(stack)
            scrollView.documentView = documentView
            container.addSubview(scrollView)
            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: container.topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
                stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: inset),
                stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -inset),
                stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: inset),
                stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -inset)
            ])
            return stack
        }

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: inset)
        ])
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
