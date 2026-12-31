import AppKit

/// Native source-list sidebar for the Settings window.
@MainActor
final class SettingsSidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class SidebarItem: NSObject {
        let tab: SettingsTab

        init(tab: SettingsTab) {
            self.tab = tab
        }
    }

    private final class SidebarCellView: NSTableCellView {
        private let iconView = NSImageView()
        private let titleLabel = NSTextField(labelWithString: "")

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.symbolConfiguration = .init(pointSize: 14, weight: .medium)
            iconView.contentTintColor = .secondaryLabelColor

            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            titleLabel.font = .systemFont(ofSize: 13)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingTail

            addSubview(iconView)
            addSubview(titleLabel)
            imageView = iconView
            textField = titleLabel
            NSLayoutConstraint.activate([
                iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 17),
                iconView.heightAnchor.constraint(equalToConstant: 17),
                titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            nil
        }

        func configure(tab: SettingsTab) {
            let title = tab.title
            iconView.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: title)
            titleLabel.stringValue = title
            setAccessibilityLabel(title)
        }
    }

    private let items: [SidebarItem]
    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    private let backgroundView = NSVisualEffectView()
    private var isProgrammaticSelection = false
    private var selectedTab: SettingsTab = .general
    var onSelectTab: ((SettingsTab) -> Void)?

    init() {
        items = SettingsTab.allCases.map { SidebarItem(tab: $0) }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func loadView() {
        backgroundView.material = .sidebar
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        backgroundView.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        view = root

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 52, left: 0, bottom: 12, right: 0)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("settings.sidebar.tab"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.rowHeight = 32
        outlineView.intercellSpacing = NSSize(width: 0, height: 2)
        outlineView.backgroundColor = .clear
        outlineView.allowsEmptySelection = false
        outlineView.allowsMultipleSelection = false
        outlineView.indentationPerLevel = 0
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.columnAutoresizingStyle = .noColumnAutoresizing
        outlineView.autoresizingMask = [.width]
        outlineView.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsDesignSystem.sidebarWidth,
            height: CGFloat(items.count) * 34
        )
        column.width = SettingsDesignSystem.sidebarWidth - 32
        scrollView.documentView = outlineView

        root.addSubview(backgroundView)
        root.addSubview(scrollView)
        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: root.topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        outlineView.reloadData()
        select(tab: selectedTab)
    }

    func select(tab: SettingsTab) {
        selectedTab = tab
        loadViewIfNeeded()
        guard let item = items.first(where: { $0.tab == tab }) else { return }
        let row = outlineView.row(forItem: item)
        guard row >= 0 else { return }
        isProgrammaticSelection = true
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        isProgrammaticSelection = false
    }

    func refreshTitles() {
        loadViewIfNeeded()
        outlineView.reloadData()
        select(tab: selectedTab)
    }

    func outlineView(_: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        item == nil ? items.count : 0
    }

    func outlineView(_: NSOutlineView, isItemExpandable _: Any) -> Bool {
        false
    }

    func outlineView(_: NSOutlineView, child index: Int, ofItem _: Any?) -> Any {
        items[index]
    }

    func outlineView(_: NSOutlineView, viewFor _: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? SidebarItem else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("settings.sidebar.cell")
        let cell = (outlineView.makeView(withIdentifier: identifier, owner: self) as? SidebarCellView)
            ?? SidebarCellView(frame: .zero)
        cell.identifier = identifier
        cell.configure(tab: item.tab)
        return cell
    }

    func outlineViewSelectionDidChange(_: Notification) {
        guard !isProgrammaticSelection else { return }
        let row = outlineView.selectedRow
        guard row >= 0, row < items.count else { return }
        let tab = items[row].tab
        selectedTab = tab
        onSelectTab?(tab)
    }
}
