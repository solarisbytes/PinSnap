import Cocoa

@MainActor
final class ShortcutSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let splitViewController = NSSplitViewController()
    private let sidebarViewController = SettingsSidebarViewController()
    private let detailViewController = SettingsDetailViewController()
    private let launchAtLoginService: LaunchAtLoginProviding
    private let savePreferencesStore: SavePreferencesStore

    var generalTabView: SettingsGeneralTabView
    var capturePinTabView: SettingsCapturePinTabView
    var saveTabView: SettingsSaveTabView
    var shortcutsTabView: SettingsShortcutsTabView
    var mcpTabView: SettingsMCPView

    private var selectedTab: SettingsTab = .general
    private var currentSnapshot: AppSettingsSnapshot
    private var lastAppliedSnapshot: AppSettingsSnapshot
    private var onApplySnapshot: ((AppSettingsSnapshot) -> Bool)?

    var onRecordingStateChanged: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    var onRefreshMCPStatus: (() -> Void)?

    var onCopyMCPConfig: (() -> Void)? {
        get { mcpTabView.onCopyMCPConfig }
        set { mcpTabView.onCopyMCPConfig = newValue }
    }

    var onRotateMCPToken: (() -> Void)? {
        get { mcpTabView.onRotateMCPToken }
        set { mcpTabView.onRotateMCPToken = newValue }
    }

    var onMCPPermissionCheck: (() -> Void)? {
        get { mcpTabView.onMCPPermissionCheck }
        set { mcpTabView.onMCPPermissionCheck = newValue }
    }

    var onMCPRetry: (() -> Void)? {
        get { mcpTabView.onMCPRetry }
        set { mcpTabView.onMCPRetry = newValue }
    }

    init(
        snapshot: AppSettingsSnapshot,
        launchAtLoginService: LaunchAtLoginProviding = SystemLaunchAtLoginService(),
        savePreferencesStore: SavePreferencesStore = SavePreferencesStore(),
        initialTab: SettingsTab = .general,
        onApply: @escaping (AppSettingsSnapshot) -> Bool
    ) {
        let normalizedSnapshot = Self.normalizedSettingsSnapshot(snapshot)
        self.launchAtLoginService = launchAtLoginService
        self.savePreferencesStore = savePreferencesStore
        currentSnapshot = normalizedSnapshot
        lastAppliedSnapshot = normalizedSnapshot
        onApplySnapshot = onApply
        generalTabView = SettingsGeneralTabView(launchAtLoginService: launchAtLoginService)
        capturePinTabView = SettingsCapturePinTabView()
        saveTabView = SettingsSaveTabView(savePreferencesStore: savePreferencesStore)
        shortcutsTabView = SettingsShortcutsTabView(shortcuts: snapshot.shortcuts)
        mcpTabView = SettingsMCPView()

        let windowSize = CGSize(width: 860, height: 650)
        let window = UtilityWindowSupport.makeWindow(title: L10n.tr("settings.window.title"), size: windowSize)
        window.styleMask.insert([.fullSizeContentView, .resizable])
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .windowBackgroundColor
        window.minSize = NSSize(width: 700, height: 520)

        super.init(window: window)
        window.delegate = self
        buildContent()
        wireCallbacks()
        applySnapshotToViews(normalizedSnapshot)
        selectTab(initialTab)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func showWindowAndActivate(tab: SettingsTab? = nil) {
        if let tab { selectTab(tab) }
        generalTabView.refreshLaunchAtLoginState()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func selectTab(_ tab: SettingsTab) {
        shortcutsTabView.cancelAllRecording()
        selectedTab = tab
        sidebarViewController.select(tab: tab)
        detailViewController.showPane(tabView(for: tab), title: tab.title)
    }

    static func normalizedSettingsSnapshot(_ snapshot: AppSettingsSnapshot) -> AppSettingsSnapshot {
        var normalized = snapshot
        normalized.ignoredBundleIDs = ShortcutStore.normalizeBundleIdentifiers(snapshot.ignoredBundleIDs)
        normalized.defaultDirectoryChange = .unchanged
        return normalized
    }

    func reload(snapshot: AppSettingsSnapshot) {
        shortcutsTabView.cancelAllRecording()
        let normalizedSnapshot = Self.normalizedSettingsSnapshot(snapshot)
        currentSnapshot = normalizedSnapshot
        lastAppliedSnapshot = normalizedSnapshot
        applySnapshotToViews(normalizedSnapshot)
        window?.title = L10n.tr("settings.window.title")
        sidebarViewController.refreshTitles()
        detailViewController.showPane(tabView(for: selectedTab), title: selectedTab.title)
        generalTabView.refreshLaunchAtLoginState()
    }

    func setMCPServerPreferencesInUI(_ prefs: MCPPreferences) {
        let normalized = prefs.normalized()
        mcpTabView.isApplyingState = true
        mcpTabView.mcpServerPort = normalized.port
        mcpTabView.mcpServerEnabled = normalized.enabled
        mcpTabView.isApplyingState = false
        currentSnapshot.mcpServerEnabled = normalized.enabled
        currentSnapshot.mcpServerPort = normalized.port
        lastAppliedSnapshot.mcpServerEnabled = normalized.enabled
        lastAppliedSnapshot.mcpServerPort = normalized.port
    }

    func updateMCPStatus(text: String, screenRecordingGranted: Bool, isError: Bool = false) {
        mcpTabView.updateMCPStatus(
            text: text,
            screenRecordingGranted: screenRecordingGranted,
            isError: isError
        )
    }

    func showMCPStatusMessage(_ message: String) {
        mcpTabView.showMCPStatusMessage(message)
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        window?.makeFirstResponder(nil)
        saveTabView.commitPendingEdits()
        capturePinTabView.commitPendingEdits()
        mcpTabView.commitPendingEdits()
        return true
    }

    func windowWillClose(_: Notification) {
        shortcutsTabView.cancelAllRecording()
        onClose?()
    }

    func windowDidBecomeKey(_: Notification) {
        generalTabView.refreshLaunchAtLoginState()
    }

    private func tabView(for tab: SettingsTab) -> NSView {
        switch tab {
        case .general: generalTabView
        case .capturePin: capturePinTabView
        case .save: saveTabView
        case .shortcuts: shortcutsTabView
        case .mcp: mcpTabView
        }
    }

    private func buildContent() {
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarViewController)
        sidebarItem.minimumThickness = SettingsDesignSystem.sidebarWidth
        sidebarItem.maximumThickness = SettingsDesignSystem.sidebarWidth
        sidebarItem.canCollapse = false
        sidebarItem.titlebarSeparatorStyle = .none
        let detailItem = NSSplitViewItem(viewController: detailViewController)
        detailItem.minimumThickness = 440
        detailItem.titlebarSeparatorStyle = .none
        if #available(macOS 26.0, *) {
            detailItem.automaticallyAdjustsSafeAreaInsets = true
        }
        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(detailItem)
        splitViewController.splitView.dividerStyle = .thin
        window?.contentViewController = splitViewController
    }

    private func applySnapshotToViews(_ snapshot: AppSettingsSnapshot) {
        generalTabView.autoCheckUpdatesEnabled = snapshot.autoCheckUpdatesEnabled
        generalTabView.appLanguage = snapshot.appLanguage
        generalTabView.refreshLaunchAtLoginState()
        capturePinTabView.delayedCaptureSeconds = snapshot.delayedCaptureSeconds
        capturePinTabView.hdrCaptureEnabled = snapshot.hdrCaptureEnabled
        capturePinTabView.magnifierEnabled = snapshot.magnifierEnabled
        capturePinTabView.windowSnappingEnabled = snapshot.windowSnappingEnabled
        capturePinTabView.copyAsFileEnabled = snapshot.copyAsFileEnabled
        capturePinTabView.defaultPinShadowEnabled = snapshot.defaultPinShadowEnabled
        capturePinTabView.defaultPinCornerRadius = snapshot.defaultPinCornerRadius
        capturePinTabView.whiteboardPreferences = snapshot.whiteboardPreferences
        saveTabView.preferences = snapshot.savePreferences
        shortcutsTabView.reload(shortcuts: snapshot.shortcuts)
        shortcutsTabView.ignoredBundleIDs = snapshot.ignoredBundleIDs
        mcpTabView.mcpServerEnabled = snapshot.mcpServerEnabled
        mcpTabView.mcpServerPort = snapshot.mcpServerPort
    }

    private func saveViewChanged() {
        var next = currentSnapshot
        next.savePreferences = saveTabView.preferences
        if saveTabView.directoryChange != .unchanged {
            next.defaultDirectoryChange = saveTabView.directoryChange
        }
        guard next != currentSnapshot else { return }
        applyCandidate(next)
    }

    private func mutateSnapshot(_ mutate: (inout AppSettingsSnapshot) -> Void) {
        var next = currentSnapshot
        mutate(&next)
        guard next != currentSnapshot else { return }
        applyCandidate(next)
    }

    private func applyCandidate(_ next: AppSettingsSnapshot) {
        guard let onApplySnapshot else { return }
        let languageChanged = next.appLanguage != currentSnapshot.appLanguage
        let previous = lastAppliedSnapshot
        guard onApplySnapshot(next) else {
            currentSnapshot = previous
            applySnapshotToViews(previous)
            return
        }
        var committed = next
        committed.defaultDirectoryChange = .unchanged
        if case let .set(url) = next.defaultDirectoryChange {
            committed.savePreferences.defaultDirectoryDisplayPath = url.path
        } else if case .clear = next.defaultDirectoryChange {
            committed.savePreferences.defaultDirectoryDisplayPath = nil
        }
        currentSnapshot = committed
        lastAppliedSnapshot = committed
        if next.defaultDirectoryChange != .unchanged {
            saveTabView.consumeDirectoryChange()
        }
        if languageChanged {
            DispatchQueue.main.async { [weak self] in
                self?.rebuildLocalizedViews()
            }
        }
    }

    private func rebuildLocalizedViews() {
        shortcutsTabView.cancelAllRecording()
        let copyHandler = mcpTabView.onCopyMCPConfig
        let rotateHandler = mcpTabView.onRotateMCPToken
        let permHandler = mcpTabView.onMCPPermissionCheck
        let retryHandler = mcpTabView.onMCPRetry
        generalTabView = SettingsGeneralTabView(launchAtLoginService: launchAtLoginService)
        capturePinTabView = SettingsCapturePinTabView()
        saveTabView = SettingsSaveTabView(savePreferencesStore: savePreferencesStore)
        shortcutsTabView = SettingsShortcutsTabView(shortcuts: currentSnapshot.shortcuts)
        mcpTabView = SettingsMCPView()
        mcpTabView.onCopyMCPConfig = copyHandler
        mcpTabView.onRotateMCPToken = rotateHandler
        mcpTabView.onMCPPermissionCheck = permHandler
        mcpTabView.onMCPRetry = retryHandler
        wireCallbacks()
        applySnapshotToViews(currentSnapshot)
        window?.title = L10n.tr("settings.window.title")
        sidebarViewController.refreshTitles()
        detailViewController.showPane(tabView(for: selectedTab), title: selectedTab.title)
        onRefreshMCPStatus?()
    }
}

@MainActor
private extension ShortcutSettingsWindowController {
    func wireCallbacks() {
        sidebarViewController.onSelectTab = { [weak self] tab in
            self?.selectTab(tab)
        }
        wireGeneralAndCaptureCallbacks()
        wireSaveAndShortcutCallbacks()
        mcpTabView.onPreferencesChanged = { [weak self] prefs in
            self?.mutateSnapshot {
                $0.mcpServerEnabled = prefs.enabled
                $0.mcpServerPort = prefs.port
            }
        }
    }

    func wireGeneralAndCaptureCallbacks() {
        generalTabView.onAutoCheckUpdatesChanged = { [weak self] enabled in
            self?.mutateSnapshot { $0.autoCheckUpdatesEnabled = enabled }
        }
        generalTabView.onLanguageChanged = { [weak self] language in
            self?.mutateSnapshot { $0.appLanguage = language }
        }
        capturePinTabView.onDelayedCaptureChanged = { [weak self] seconds in
            self?.mutateSnapshot { $0.delayedCaptureSeconds = seconds }
        }
        capturePinTabView.onHDRCaptureChanged = { [weak self] enabled in
            self?.mutateSnapshot { $0.hdrCaptureEnabled = enabled }
        }
        capturePinTabView.onMagnifierChanged = { [weak self] enabled in
            self?.mutateSnapshot { $0.magnifierEnabled = enabled }
        }
        capturePinTabView.onWindowSnappingChanged = { [weak self] enabled in
            self?.mutateSnapshot { $0.windowSnappingEnabled = enabled }
        }
    }

    func wireSaveAndShortcutCallbacks() {
        capturePinTabView.onCopyAsFileChanged = { [weak self] enabled in
            self?.mutateSnapshot { $0.copyAsFileEnabled = enabled }
        }
        capturePinTabView.onDefaultPinShadowChanged = { [weak self] enabled in
            self?.mutateSnapshot { $0.defaultPinShadowEnabled = enabled }
        }
        capturePinTabView.onDefaultPinCornerRadiusChanged = { [weak self] radius in
            self?.mutateSnapshot { $0.defaultPinCornerRadius = radius }
        }
        capturePinTabView.onWhiteboardPreferencesChanged = { [weak self] prefs in
            self?.mutateSnapshot { $0.whiteboardPreferences = prefs }
        }
        saveTabView.onChange = { [weak self] in
            self?.saveViewChanged()
        }
        shortcutsTabView.onShortcutsChanged = { [weak self] shortcuts in
            self?.mutateSnapshot { $0.shortcuts = shortcuts }
        }
        shortcutsTabView.onIgnoredBundleIDsChanged = { [weak self] ids in
            self?.mutateSnapshot { $0.ignoredBundleIDs = ids }
        }
        shortcutsTabView.onRecordingStateChanged = { [weak self] active in
            self?.onRecordingStateChanged?(active)
        }
    }
}
