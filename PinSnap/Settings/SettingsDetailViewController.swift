import Cocoa

@MainActor
final class SettingsDetailViewController: NSViewController {
    private let titleLabel = NSTextField(labelWithString: "")
    private let paneContainer = NSView()
    private weak var currentPane: NSView?

    override func loadView() {
        let root = SettingsThemedView(backgroundColor: { SettingsPalette.contentBackground })
        if #available(macOS 26.0, *) {
            root.prefersCompactControlSizeMetrics = true
        }
        view = root

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        let headerInner = NSView()
        headerInner.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = SettingsPalette.label
        titleLabel.lineBreakMode = .byTruncatingTail

        paneContainer.translatesAutoresizingMaskIntoConstraints = false

        headerInner.addSubview(titleLabel)
        header.addSubview(headerInner)
        root.addSubview(header)
        root.addSubview(paneContainer)

        let headerMaxWidth = headerInner.widthAnchor.constraint(equalToConstant: 560)
        headerMaxWidth.priority = .defaultHigh
        let headerFillWidth = headerInner.widthAnchor.constraint(equalTo: header.widthAnchor)
        headerFillWidth.priority = .defaultLow

        let safeGuide = root.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: safeGuide.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: safeGuide.trailingAnchor),
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.heightAnchor.constraint(equalToConstant: 52),

            headerInner.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            headerInner.leadingAnchor.constraint(greaterThanOrEqualTo: header.leadingAnchor),
            headerInner.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor),
            headerInner.topAnchor.constraint(equalTo: header.topAnchor),
            headerInner.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            headerMaxWidth,
            headerFillWidth,

            titleLabel.leadingAnchor.constraint(equalTo: headerInner.leadingAnchor, constant: 32),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerInner.trailingAnchor, constant: -32),
            titleLabel.centerYAnchor.constraint(equalTo: headerInner.centerYAnchor),

            paneContainer.leadingAnchor.constraint(equalTo: safeGuide.leadingAnchor),
            paneContainer.trailingAnchor.constraint(equalTo: safeGuide.trailingAnchor),
            paneContainer.topAnchor.constraint(equalTo: header.bottomAnchor),
            paneContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    func showPane(_ pane: NSView, title: String) {
        loadViewIfNeeded()
        if let previousPane = currentPane, previousPane !== pane {
            previousPane.removeFromSuperview()
        }
        titleLabel.stringValue = title
        pane.translatesAutoresizingMaskIntoConstraints = false
        if pane.superview !== paneContainer {
            paneContainer.addSubview(pane)
            NSLayoutConstraint.activate([
                pane.leadingAnchor.constraint(equalTo: paneContainer.leadingAnchor),
                pane.trailingAnchor.constraint(equalTo: paneContainer.trailingAnchor),
                pane.topAnchor.constraint(equalTo: paneContainer.topAnchor),
                pane.bottomAnchor.constraint(equalTo: paneContainer.bottomAnchor)
            ])
        }
        currentPane = pane
    }
}
