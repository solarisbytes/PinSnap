import AppKit

/// Native source-list sidebar for the Settings window.
/// Lets `NSSplitViewItem(sidebarWithViewController:)` render macOS native translucent/Liquid Glass
/// sidebar chrome and standard `.sourceList` selection highlights without custom overlays.
@MainActor
final class SettingsSidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class SidebarItem: NSObject {
        let tab: SettingsTab

        init(tab: SettingsTab) {
            self.tab = tab
        }
    }

    private let items: [SidebarItem]
    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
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
        let root = NSView()
        view = root

        configureOutlineView()
        scrollView.documentView = outlineView
        root.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    private func configureOutlineView() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 52, left: 0, bottom: 12, right: 0)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("settings.sidebar.tab"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 120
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
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.autoresizingMask = [.width]
        outlineView.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsDesignSystem.sidebarWidth,
            height: CGFloat(items.count) * 34
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        outlineView.reloadData()
        select(tab: selectedTab)
    }

    func select(tab: SettingsTab) {
        loadViewIfNeeded()
        guard let item = items.first(where: { $0.tab == tab }) else { return }
        let row = outlineView.row(forItem: item)
        guard row >= 0 else { return }

        selectedTab = tab
        isProgrammaticSelection = true
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        isProgrammaticSelection = false
        refreshVisibleItems()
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
        let cell = (outlineView.makeView(withIdentifier: identifier, owner: self) as? SettingsSidebarCellView)
            ?? SettingsSidebarCellView(frame: .zero)
        cell.identifier = identifier
        cell.configure(tab: item.tab, selected: item.tab == selectedTab)
        return cell
    }

    func outlineViewSelectionDidChange(_: Notification) {
        guard !isProgrammaticSelection else { return }
        let row = outlineView.selectedRow
        guard row >= 0, row < items.count else { return }
        let tab = items[row].tab
        guard tab != selectedTab else { return }
        selectedTab = tab
        refreshVisibleItems()
        onSelectTab?(tab)
    }

    private func refreshVisibleItems() {
        for row in 0 ..< items.count {
            let selected = items[row].tab == selectedTab
            if let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SettingsSidebarCellView {
                cell.configure(tab: items[row].tab, selected: selected)
            }
        }
    }
}

@MainActor
final class SettingsSidebarCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var isSelectedRow = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = SettingsPalette.label

        addSubview(iconView)
        addSubview(titleLabel)
        imageView = iconView
        textField = titleLabel
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    func configure(tab: SettingsTab, selected: Bool) {
        isSelectedRow = selected
        let title = tab.title
        iconView.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: title)
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .regular)
        setAccessibilityLabel(title)
        applyColors()
    }

    private func applyColors() {
        if backgroundStyle == .emphasized {
            iconView.contentTintColor = .alternateSelectedControlTextColor
            titleLabel.textColor = .alternateSelectedControlTextColor
        } else {
            iconView.contentTintColor = isSelectedRow ? SettingsPalette.accent : SettingsPalette.secondary
            titleLabel.textColor = SettingsPalette.label
        }
    }
}
