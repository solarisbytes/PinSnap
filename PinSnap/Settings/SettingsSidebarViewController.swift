import AppKit
import QuartzCore

/// Native source-list sidebar for the Settings window.
/// Lets `NSSplitViewItem(sidebarWithViewController:)` render macOS 26+ floating Liquid Glass
/// (and macOS 14–15 native translucent sidebar chrome) without an opaque background view.
@MainActor
final class SettingsSidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class SidebarItem: NSObject {
        let tab: SettingsTab

        init(tab: SettingsTab) {
            self.tab = tab
        }
    }

    private static let selectionSlideAnimationKey = "selectionSlide"

    private let items: [SidebarItem]
    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    private let selectionIndicator = SettingsSidebarSelectionView(frame: .zero)
    private var isProgrammaticSelection = false
    private var selectedTab: SettingsTab = .general
    private var indicatorTab: SettingsTab?
    private weak var observedWindow: NSWindow?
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
        outlineView.rowHeight = SettingsSidebarMetrics.rowHeight
        outlineView.intercellSpacing = NSSize(width: 0, height: SettingsSidebarMetrics.rowSpacing)
        outlineView.backgroundColor = .clear
        outlineView.allowsEmptySelection = false
        outlineView.allowsMultipleSelection = false
        outlineView.indentationPerLevel = 0
        outlineView.selectionHighlightStyle = .none
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.autoresizingMask = [.width]
        outlineView.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsDesignSystem.sidebarWidth,
            height: CGFloat(items.count) * (SettingsSidebarMetrics.rowHeight + SettingsSidebarMetrics.rowSpacing)
        )
        selectionIndicator.frame = .zero
        outlineView.addSubview(selectionIndicator, positioned: .below, relativeTo: nil)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        outlineView.reloadData()
        select(tab: selectedTab)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        installWindowKeyObserversIfNeeded()
        selectionIndicator.isWindowActive = view.window?.isKeyWindow ?? true
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        removeWindowKeyObservers()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateSelectionIndicator(animated: false, layoutRows: false)
    }

    private var isMotionEnabledForWindow: Bool {
        view.window?.isVisible == true && !SettingsAnimation.reduceMotion
    }

    func select(tab: SettingsTab) {
        loadViewIfNeeded()
        guard let item = items.first(where: { $0.tab == tab }) else { return }
        let row = outlineView.row(forItem: item)
        guard row >= 0 else { return }

        if selectedTab == tab, indicatorTab == tab, outlineView.selectedRow == row {
            return
        }

        let shouldAnimate = indicatorTab != nil && indicatorTab != tab && isMotionEnabledForWindow
        selectedTab = tab
        isProgrammaticSelection = true
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        isProgrammaticSelection = false
        refreshVisibleItems(animated: shouldAnimate)
        updateSelectionIndicator(animated: shouldAnimate)
    }

    func refreshTitles() {
        loadViewIfNeeded()
        indicatorTab = nil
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
        cell.configure(tab: item.tab, selected: item.tab == selectedTab, animated: false)
        return cell
    }

    func outlineView(_: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("settings.sidebar.row")
        let rowView = (outlineView.makeView(withIdentifier: identifier, owner: self) as? SettingsSidebarRowView)
            ?? SettingsSidebarRowView()
        rowView.identifier = identifier
        if let item = item as? SidebarItem {
            rowView.isSelectedState = item.tab == selectedTab
        }
        rowView.onPressSelectedRow = { [weak self] in
            self?.selectionIndicator.animatePressPulse()
        }
        return rowView
    }

    func outlineView(_: NSOutlineView, didAdd _: NSTableRowView, forRow _: Int) {
        ensureSelectionIndicatorBehindRows()
    }

    func outlineViewSelectionDidChange(_: Notification) {
        guard !isProgrammaticSelection else { return }
        let row = outlineView.selectedRow
        guard row >= 0, row < items.count else { return }
        let tab = items[row].tab
        guard tab != selectedTab else { return }
        selectedTab = tab
        let shouldAnimate = isMotionEnabledForWindow
        refreshVisibleItems(animated: shouldAnimate)
        updateSelectionIndicator(animated: shouldAnimate)
        onSelectTab?(tab)
    }

    private func refreshVisibleItems(animated: Bool) {
        for row in 0 ..< items.count {
            let selected = items[row].tab == selectedTab
            if let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SettingsSidebarCellView {
                cell.configure(tab: items[row].tab, selected: selected, animated: animated)
            }
            if let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) as? SettingsSidebarRowView {
                rowView.isSelectedState = selected
            }
        }
    }

    private func ensureSelectionIndicatorBehindRows() {
        guard selectionIndicator.superview !== outlineView || outlineView.subviews.first !== selectionIndicator else {
            return
        }
        // Reorder in-place without removing from superview so active Core Animation
        // springs and NSGlassEffectView state are preserved.
        outlineView.addSubview(selectionIndicator, positioned: .below, relativeTo: nil)
    }

    private func updateSelectionIndicator(animated: Bool, layoutRows: Bool = true) {
        guard let row = items.firstIndex(where: { $0.tab == selectedTab }) else { return }
        if layoutRows { outlineView.layoutSubtreeIfNeeded() }
        let rowRect = outlineView.rect(ofRow: row)
        guard rowRect.height > 0 else { return }
        ensureSelectionIndicatorBehindRows()

        let target = SettingsSidebarMetrics.pillRect(for: rowRect)
        let previousFrame = selectionIndicator.frame
        if !animated, indicatorTab == selectedTab, previousFrame == target {
            return
        }

        let shouldAnimate = animated
            && indicatorTab != nil
            && indicatorTab != selectedTab
            && isMotionEnabledForWindow
            && previousFrame.height > 0
            && previousFrame != target

        applyIndicatorFrame(target, from: previousFrame, animated: shouldAnimate)
        indicatorTab = selectedTab
    }

    private func applyIndicatorFrame(_ target: NSRect, from previousFrame: NSRect, animated: Bool) {
        let indicatorLayer = selectionIndicator.layer
        let anchor = indicatorLayer?.anchorPoint ?? .zero
        let targetPosition = SettingsAnimation.layerPosition(for: target, anchorPoint: anchor)
        let fromPosition = resolvedStartPosition(
            from: previousFrame,
            anchor: anchor,
            animated: animated,
            layer: indicatorLayer
        )

        SettingsAnimation.withoutImplicitActions {
            selectionIndicator.frame = target
        }

        guard animated, let indicatorLayer else {
            indicatorLayer?.removeAnimation(forKey: Self.selectionSlideAnimationKey)
            return
        }
        let spring = CASpringAnimation(keyPath: "position")
        spring.fromValue = NSValue(point: fromPosition)
        spring.toValue = NSValue(point: targetPosition)
        spring.mass = 1
        spring.stiffness = 340
        spring.damping = 28
        spring.initialVelocity = 0
        spring.duration = spring.settlingDuration
        indicatorLayer.add(spring, forKey: Self.selectionSlideAnimationKey)
        selectionIndicator.animateLiquidTravel(verticalDistance: abs(targetPosition.y - fromPosition.y))
    }

    private func resolvedStartPosition(
        from previousFrame: NSRect,
        anchor: CGPoint,
        animated: Bool,
        layer: CALayer?
    ) -> CGPoint {
        guard animated,
              let layer,
              layer.animation(forKey: Self.selectionSlideAnimationKey) != nil,
              let presentation = layer.presentation()
        else {
            return SettingsAnimation.layerPosition(for: previousFrame, anchorPoint: anchor)
        }
        return presentation.position
    }

    private func installWindowKeyObserversIfNeeded() {
        guard let window = view.window, observedWindow !== window else { return }
        removeWindowKeyObservers()
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(windowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: window
        )
        center.addObserver(
            self,
            selector: #selector(windowDidResignKey(_:)),
            name: NSWindow.didResignKeyNotification,
            object: window
        )
        observedWindow = window
    }

    private func removeWindowKeyObservers() {
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: observedWindow)
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: observedWindow)
        observedWindow = nil
    }

    @objc
    private func windowDidBecomeKey(_: Notification) {
        selectionIndicator.isWindowActive = true
    }

    @objc
    private func windowDidResignKey(_: Notification) {
        selectionIndicator.isWindowActive = false
    }
}
