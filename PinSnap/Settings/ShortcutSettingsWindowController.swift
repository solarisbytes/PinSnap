import Cocoa

struct AppSettingsSnapshot: Equatable {
    var shortcuts: [HotKeyAction: HotKeyShortcut]
    var ignoredBundleIDs: [String]
    var copyAsFileEnabled: Bool
    var magnifierEnabled: Bool = true
    var windowSnappingEnabled: Bool = false
    var autoCheckUpdatesEnabled: Bool = true
    var delayedCaptureSeconds: Int = 3
    var defaultPinShadowEnabled: Bool = true
    var defaultPinCornerRadius: CGFloat = PinGeometry.defaultCornerRadius
    var savePreferences: SavePreferences = .default
    var defaultDirectoryChange: SaveDirectoryChange = .unchanged
    var appLanguage: AppLanguage = .system
    var whiteboardPreferences: WhiteboardPreferences = .default
    var hdrCaptureEnabled: Bool = false
    var mcpServerEnabled: Bool = false
    var mcpServerPort: Int = MCPPreferences.defaultPort
}

enum SettingsTab: String, CaseIterable {
    case general
    case capturePin
    case save
    case shortcuts

    var title: String {
        switch self {
        case .general: L10n.tr("settings.tab.general")
        case .capturePin: L10n.tr("settings.tab.capturePin")
        case .save: L10n.tr("settings.tab.save")
        case .shortcuts: L10n.tr("settings.tab.shortcuts")
        }
    }
}

@MainActor
final class ShortcutSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let rootViewController = NSViewController()
    private let tabController = NSTabViewController()
    private let generalTabView: SettingsGeneralTabView
    private let capturePinTabView = SettingsCapturePinTabView()
    let saveTabView: SettingsSaveTabView
    private let shortcutsTabView: SettingsShortcutsTabView
    private let statusLabel = NSTextField(wrappingLabelWithString: "")

    private var onApplySnapshot: ((AppSettingsSnapshot) -> Bool)?
    var onRecordingStateChanged: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    var onCopyMCPConfig: (() -> Void)? {
        get { generalTabView.onCopyMCPConfig }
        set { generalTabView.onCopyMCPConfig = newValue }
    }

    var onRotateMCPToken: (() -> Void)? {
        get { generalTabView.onRotateMCPToken }
        set { generalTabView.onRotateMCPToken = newValue }
    }

    var onMCPPermissionCheck: (() -> Void)? {
        get { generalTabView.onMCPPermissionCheck }
        set { generalTabView.onMCPPermissionCheck = newValue }
    }

    var onMCPRetry: (() -> Void)? {
        get { generalTabView.onMCPRetry }
        set { generalTabView.onMCPRetry = newValue }
    }

    init(
        snapshot: AppSettingsSnapshot,
        launchAtLoginService: LaunchAtLoginProviding = SystemLaunchAtLoginService(),
        savePreferencesStore: SavePreferencesStore = SavePreferencesStore(),
        initialTab: SettingsTab = .general,
        onApply: @escaping (AppSettingsSnapshot) -> Bool
    ) {
        onApplySnapshot = onApply
        generalTabView = SettingsGeneralTabView(launchAtLoginService: launchAtLoginService)
        saveTabView = SettingsSaveTabView(savePreferencesStore: savePreferencesStore)
        shortcutsTabView = SettingsShortcutsTabView(shortcuts: snapshot.shortcuts)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 660),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("settings.window.title")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        rootViewController.view = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 660))
        window.contentViewController = rootViewController

        applySnapshotToViews(snapshot)
        buildContent(initialTab: initialTab)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func showWindowAndActivate(tab: SettingsTab? = nil) {
        if let tab {
            selectTab(tab)
        }
        generalTabView.refreshLaunchAtLoginState()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func selectTab(_ tab: SettingsTab) {
        guard let index = tabController.tabViewItems.firstIndex(where: {
            ($0.identifier as? String) == tab.rawValue
        }) else { return }
        tabController.selectedTabViewItemIndex = index
    }

    func reload(snapshot: AppSettingsSnapshot) {
        shortcutsTabView.cancelAllRecording()
        applySnapshotToViews(snapshot)
        window?.title = L10n.tr("settings.window.title")
        for item in tabController.tabViewItems {
            guard let raw = item.identifier as? String, let tab = SettingsTab(rawValue: raw) else { continue }
            item.label = tab.title
        }
        generalTabView.refreshLaunchAtLoginState()
        statusLabel.stringValue = ""
    }

    func setMCPServerEnabledInUI(_ enabled: Bool) {
        generalTabView.mcpServerEnabled = enabled
    }

    func updateMCPStatus(text: String, screenRecordingGranted: Bool, isError: Bool = false) {
        generalTabView.updateMCPStatus(text: text, screenRecordingGranted: screenRecordingGranted, isError: isError)
    }

    func showMCPStatusMessage(_ message: String) {
        statusLabel.stringValue = message
    }

    func windowWillClose(_: Notification) {
        shortcutsTabView.cancelAllRecording()
        onClose?()
    }

    func windowDidBecomeKey(_: Notification) {
        generalTabView.refreshLaunchAtLoginState()
    }

    private func applySnapshotToViews(_ snapshot: AppSettingsSnapshot) {
        generalTabView.magnifierEnabled = snapshot.magnifierEnabled
        generalTabView.windowSnappingEnabled = snapshot.windowSnappingEnabled
        generalTabView.copyAsFileEnabled = snapshot.copyAsFileEnabled
        generalTabView.autoCheckUpdatesEnabled = snapshot.autoCheckUpdatesEnabled
        generalTabView.appLanguage = snapshot.appLanguage
        generalTabView.mcpServerEnabled = snapshot.mcpServerEnabled
        generalTabView.mcpServerPort = snapshot.mcpServerPort
        capturePinTabView.delayedCaptureSeconds = snapshot.delayedCaptureSeconds
        capturePinTabView.defaultPinShadowEnabled = snapshot.defaultPinShadowEnabled
        capturePinTabView.defaultPinCornerRadius = snapshot.defaultPinCornerRadius
        capturePinTabView.whiteboardPreferences = snapshot.whiteboardPreferences
        capturePinTabView.hdrCaptureEnabled = snapshot.hdrCaptureEnabled
        capturePinTabView.ignoredBundleIDs = snapshot.ignoredBundleIDs
        saveTabView.preferences = snapshot.savePreferences
        shortcutsTabView.reload(shortcuts: snapshot.shortcuts)
    }

    private func buildContent(initialTab: SettingsTab) {
        let contentView = rootViewController.view
        tabController.tabStyle = .segmentedControlOnTop
        rootViewController.addChild(tabController)
        tabController.view.translatesAutoresizingMaskIntoConstraints = false
        addTab(.general, view: generalTabView)
        addTab(.capturePin, view: capturePinTabView)
        addTab(.save, view: saveTabView)
        addTab(.shortcuts, view: shortcutsTabView)
        selectTab(initialTab)

        generalTabView.onStatusMessage = { [weak self] in self?.statusLabel.stringValue = $0 }
        saveTabView.onStatusMessage = { [weak self] in self?.statusLabel.stringValue = $0 }
        shortcutsTabView.onStatusMessage = { [weak self] in self?.statusLabel.stringValue = $0 }
        shortcutsTabView.onRecordingStateChanged = { [weak self] isRecording in
            self?.onRecordingStateChanged?(isRecording)
        }

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .systemOrange
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let buttonsRow = buildButtonsRow()
        buttonsRow.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(tabController.view)
        contentView.addSubview(statusLabel)
        contentView.addSubview(buttonsRow)

        NSLayoutConstraint.activate([
            tabController.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            tabController.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            tabController.view.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            tabController.view.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            statusLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            statusLabel.bottomAnchor.constraint(equalTo: buttonsRow.topAnchor, constant: -8),
            buttonsRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            buttonsRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    private func addTab(_ tab: SettingsTab, view: NSView) {
        let viewController = NSViewController()
        viewController.view = view
        let item = NSTabViewItem(viewController: viewController)
        item.identifier = tab.rawValue
        item.label = tab.title
        tabController.addTabViewItem(item)
    }

    private func buildButtonsRow() -> NSStackView {
        let resetButton = NSButton(
            title: L10n.tr("settings.button.reset"),
            target: self,
            action: #selector(resetClicked(_:))
        )
        resetButton.bezelStyle = .rounded

        let saveButton = NSButton(
            title: L10n.tr("settings.button.save"),
            target: self,
            action: #selector(saveClicked(_:))
        )
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let buttons = NSStackView(views: [resetButton, saveButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        return buttons
    }

    @objc
    private func resetClicked(_: NSButton) {
        var defaults: [HotKeyAction: HotKeyShortcut] = [:]
        for action in HotKeyAction.allCases {
            if let def = action.defaultShortcut {
                defaults[action] = def
            }
        }
        var defaultSave = SavePreferences.default
        defaultSave.defaultDirectoryDisplayPath = saveTabView.preferences.defaultDirectoryDisplayPath
        reload(snapshot: AppSettingsSnapshot(
            shortcuts: defaults,
            ignoredBundleIDs: [],
            copyAsFileEnabled: false,
            magnifierEnabled: true,
            windowSnappingEnabled: false,
            autoCheckUpdatesEnabled: true,
            delayedCaptureSeconds: 3,
            defaultPinShadowEnabled: true,
            defaultPinCornerRadius: PinGeometry.defaultCornerRadius,
            savePreferences: defaultSave,
            appLanguage: .system,
            whiteboardPreferences: .default,
            hdrCaptureEnabled: false
        ))
    }

    @objc
    private func saveClicked(_: NSButton) {
        guard let onApplySnapshot else { return }
        shortcutsTabView.cancelAllRecording()
        guard generalTabView.isMCPPortValid else {
            generalTabView.showMCPPortValidationError()
            statusLabel.stringValue = L10n.tr("settings.mcp.invalidPort")
            return
        }
        let shortcuts = shortcutsTabView.currentShortcuts()
        if let conflict = ShortcutStore.findConflict(in: shortcuts) {
            let alert = NSAlert()
            alert.messageText = L10n.tr("settings.shortcuts.duplicateTitle")
            alert.informativeText = L10n.format(
                "settings.shortcuts.duplicateMessage",
                conflict.0.title,
                conflict.1.title
            )
            alert.runModal()
            return
        }
        let snapshot = AppSettingsSnapshot(
            shortcuts: shortcuts,
            ignoredBundleIDs: capturePinTabView.ignoredBundleIDs,
            copyAsFileEnabled: generalTabView.copyAsFileEnabled,
            magnifierEnabled: generalTabView.magnifierEnabled,
            windowSnappingEnabled: generalTabView.windowSnappingEnabled,
            autoCheckUpdatesEnabled: generalTabView.autoCheckUpdatesEnabled,
            delayedCaptureSeconds: capturePinTabView.delayedCaptureSeconds,
            defaultPinShadowEnabled: capturePinTabView.defaultPinShadowEnabled,
            defaultPinCornerRadius: capturePinTabView.defaultPinCornerRadius,
            savePreferences: saveTabView.preferences,
            defaultDirectoryChange: saveTabView.directoryChange,
            appLanguage: generalTabView.appLanguage,
            whiteboardPreferences: capturePinTabView.whiteboardPreferences,
            hdrCaptureEnabled: capturePinTabView.hdrCaptureEnabled,
            mcpServerEnabled: generalTabView.mcpServerEnabled,
            mcpServerPort: generalTabView.mcpServerPort
        )
        if onApplySnapshot(snapshot) {
            close()
        }
    }
}
