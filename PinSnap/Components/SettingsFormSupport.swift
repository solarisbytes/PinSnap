import AppKit

@MainActor
enum SettingsFormSupport {
    static func makeFormStack(in container: NSView, spacing: CGFloat = 12, inset: CGFloat = 18) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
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
        let row = NSStackView(views: [UIComponentFactory.label(labelText), popUp])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }
}
