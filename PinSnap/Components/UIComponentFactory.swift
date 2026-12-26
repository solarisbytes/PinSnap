import AppKit

/// Factory for shared AppKit labels, separators, popups, buttons, and menus to keep page/dock assembly declarative.
@MainActor
enum UIComponentFactory {
    static func label(
        _ text: String,
        fontSize: CGFloat = 12,
        weight: NSFont.Weight = .medium,
        color: NSColor = .labelColor
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: fontSize, weight: weight)
        label.textColor = color
        return label
    }

    static func noteLabel(
        _ text: String,
        fontSize: CGFloat = 11,
        color: NSColor = .secondaryLabelColor,
        wrapping: Bool = true
    ) -> NSTextField {
        let label = wrapping ? NSTextField(wrappingLabelWithString: text) : NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: fontSize)
        label.textColor = color
        return label
    }

    static func roundedSmallButton(
        title: String,
        target: AnyObject?,
        action: Selector?,
        tag: Int = 0
    ) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.tag = tag
        return button
    }

    /// Vertical 1pt separator line suitable as a row item inside a horizontal NSStackView.
    static func verticalSeparator(
        color: NSColor = NSColor(white: 1, alpha: 0.22),
        length: CGFloat = 18
    ) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = color.cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 1),
            view.heightAnchor.constraint(equalToConstant: length)
        ])
        return view
    }

    static func horizontalBoxSeparator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    static func labeledRow(
        _ title: String,
        control: NSView,
        labelFontSize: CGFloat = 12,
        labelWeight: NSFont.Weight = .regular,
        labelColor: NSColor = .labelColor,
        spacing: CGFloat = 8
    ) -> NSStackView {
        let label = label(title, fontSize: labelFontSize, weight: labelWeight, color: labelColor)
        let row = NSStackView(views: [label, NSView(), control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = spacing
        return row
    }

    @discardableResult
    static func configurePopup(
        _ popup: NSPopUpButton,
        options: [(title: String, rawValue: String)],
        target: AnyObject?,
        action: Selector?,
        maxWidth: CGFloat? = nil
    ) -> NSPopUpButton {
        popup.controlSize = .small
        popup.target = target
        popup.action = action
        for option in options {
            popup.addItem(withTitle: option.title)
            popup.lastItem?.representedObject = option.rawValue
        }
        if let maxWidth {
            popup.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth).isActive = true
        }
        return popup
    }

    static func selectPopupItem(_ popup: NSPopUpButton, rawValue: String, fallbackFirst: Bool = false) {
        if let item = popup.itemArray.first(where: { ($0.representedObject as? String) == rawValue }) {
            popup.select(item)
        } else if fallbackFirst, popup.numberOfItems > 0 {
            popup.selectItem(at: 0)
        }
    }

    static func menuItem(
        title: String,
        symbol: String? = nil,
        image: NSImage? = nil,
        state: NSControl.StateValue = .off,
        tag: Int = 0,
        target: AnyObject? = nil,
        action: Selector? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target
        item.tag = tag
        item.image = image ?? symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.state = state
        return item
    }

    static func autoMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        return menu
    }
}
