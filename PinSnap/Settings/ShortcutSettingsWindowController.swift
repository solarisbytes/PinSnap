import Cocoa

@MainActor
final class ShortcutSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let rootViewController = NSViewController()
    private let generalTabView: SettingsGeneralTabView
    private let capturePinTabView = SettingsCapturePinTabView()
    let saveTabView: SettingsSaveTabView
    private let shortcutsTabView: SettingsShortcutsTabView

    private var sidebarItems: [SettingsTab: SettingsSidebarItemView] = [:]
    private let paneContainer = NSView()
    private let headerIconView = NSImageView()
    private let headerTitleLabel = NSTextField(labelWithString: "")
    private let headerSubtitleLabel = NSTextField(labelWithString: "")
    private var selectedTab: SettingsTab = .general
    private let statusLabel = UIComponentFactory.noteLabel("", fontSize: 11, color: .systemOrange)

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

        let windowSize = CGSize(width: 720, height: 600)
        let window = UtilityWindowSupport.makeWindow(title: L10n.tr("settings.window.title"), size: windowSize)
        window.styleMask.insert([.fullSizeContentView, .resizable])
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 650, height: 520)

        super.init(window: window)
        window.delegate = self
        rootViewController.view = NSView(frame: NSRect(origin: .zero, size: windowSize))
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
        if let tab { selectTab(tab) }
        generalTabView.refreshLaunchAtLoginState()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func selectTab(_ tab: SettingsTab) {
        selectedTab = tab
        for (candidate, item) in sidebarItems {
            item.isSelected = candidate == tab
        }
        headerIconView.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
        headerTitleLabel.stringValue = tab.title
        headerSubtitleLabel.stringValue = tab.subtitle
        let nextView = tabView(for: tab)
        paneContainer.subviews.forEach { $0.removeFromSuperview() }
        nextView.translatesAutoresizingMaskIntoConstraints = false
        paneContainer.addSubview(nextView)
        NSLayoutConstraint.activate([
            nextView.leadingAnchor.constraint(equalTo: paneContainer.leadingAnchor),
            nextView.trailingAnchor.constraint(equalTo: paneContainer.trailingAnchor),
            nextView.topAnchor.constraint(equalTo: paneContainer.topAnchor),
            nextView.bottomAnchor.constraint(equalTo: paneContainer.bottomAnchor)
        ])
    }

    func reload(snapshot: AppSettingsSnapshot) {
        shortcutsTabView.cancelAllRecording()
        applySnapshotToViews(snapshot)
        window?.title = L10n.tr("settings.window.title")
        sidebarItems.values.forEach { $0.refreshTitle() }
        headerTitleLabel.stringValue = selectedTab.title
        headerSubtitleLabel.stringValue = selectedTab.subtitle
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

    private func tabView(for tab: SettingsTab) -> NSView {
        switch tab {
        case .general: generalTabView
        case .capturePin: capturePinTabView
        case .save: saveTabView
        case .shortcuts: shortcutsTabView
        }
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

    @objc
    private func resetClicked(_: NSButton) {
        var defaults: [HotKeyAction: HotKeyShortcut] = [:]
        for action in HotKeyAction.allCases {
            if let def = action.defaultShortcut { defaults[action] = def }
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
            selectTab(.general)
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
        if onApplySnapshot(snapshot) { close() }
    }
}

private extension ShortcutSettingsWindowController {
    func buildContent(initialTab: SettingsTab) {
        let contentView = rootViewController.view
        let sidebar = buildSidebar()
        let divider = SettingsDesignSystem.makeHairlineDivider(orientation: .vertical)
        let detail = buildDetailPane()
        [sidebar, divider, detail].forEach { contentView.addSubview($0) }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: contentView.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: SettingsDesignSystem.sidebarWidth),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: contentView.topAnchor),
            divider.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            detail.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            detail.topAnchor.constraint(equalTo: contentView.topAnchor),
            detail.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        generalTabView.onStatusMessage = { [weak self] in self?.statusLabel.stringValue = $0 }
        saveTabView.onStatusMessage = { [weak self] in self?.statusLabel.stringValue = $0 }
        shortcutsTabView.onStatusMessage = { [weak self] in self?.statusLabel.stringValue = $0 }
        shortcutsTabView.onRecordingStateChanged = { [weak self] in self?.onRecordingStateChanged?($0) }
        selectTab(initialTab)
    }

    func buildSidebar() -> NSView {
        let (surface, content) = SettingsDesignSystem.makeSidebarSurfaceView()
        let appIcon = NSImageView(image: NSApp.applicationIconImage)
        appIcon.translatesAutoresizingMaskIntoConstraints = false
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        let appNameLabel = UIComponentFactory.label("PinSnap", fontSize: 15, weight: .semibold)
        let brandRow = UIComponentFactory.row([appIcon, appNameLabel], spacing: 8)
        brandRow.translatesAutoresizingMaskIntoConstraints = false

        let navStack = NSStackView()
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 4
        navStack.translatesAutoresizingMaskIntoConstraints = false
        for tab in SettingsTab.allCases {
            let item = SettingsSidebarItemView(tab: tab)
            item.onSelect = { [weak self] selected in
                self?.shortcutsTabView.cancelAllRecording()
                self?.selectTab(selected)
            }
            sidebarItems[tab] = item
            navStack.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let versionLabel = UIComponentFactory.label("PinSnap \(version)", fontSize: 11, color: .tertiaryLabelColor)
        versionLabel.translatesAutoresizingMaskIntoConstraints = false

        [brandRow, navStack, versionLabel].forEach { content.addSubview($0) }
        NSLayoutConstraint.activate([
            appIcon.widthAnchor.constraint(equalToConstant: 26),
            appIcon.heightAnchor.constraint(equalToConstant: 26),
            brandRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            brandRow.topAnchor.constraint(equalTo: content.topAnchor, constant: 44),
            navStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            navStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            navStack.topAnchor.constraint(equalTo: brandRow.bottomAnchor, constant: 18),
            versionLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            versionLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
        return surface
    }

    func buildDetailPane() -> NSView {
        let pane = SettingsThemedView(backgroundColor: { .windowBackgroundColor })

        let headerRow = buildHeaderRow()
        let headerDivider = SettingsDesignSystem.makeHairlineDivider()
        let footerDivider = SettingsDesignSystem.makeHairlineDivider()
        let footerBar = buildFooterBar()
        paneContainer.translatesAutoresizingMaskIntoConstraints = false
        [headerRow, headerDivider, paneContainer, footerDivider, footerBar].forEach { pane.addSubview($0) }
        NSLayoutConstraint.activate([
            headerRow.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 22),
            headerRow.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -22),
            headerRow.topAnchor.constraint(equalTo: pane.topAnchor, constant: 24),
            headerDivider.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            headerDivider.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            paneContainer.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            paneContainer.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            paneContainer.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            paneContainer.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),
            footerDivider.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerBar.topAnchor),
            footerBar.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            footerBar.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            footerBar.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            footerBar.heightAnchor.constraint(equalToConstant: 52)
        ])
        return pane
    }

    func buildHeaderRow() -> NSStackView {
        headerIconView.translatesAutoresizingMaskIntoConstraints = false
        headerIconView.contentTintColor = .controlAccentColor
        headerIconView.symbolConfiguration = .init(pointSize: 19, weight: .semibold)
        headerIconView.widthAnchor.constraint(equalToConstant: 24).isActive = true
        headerIconView.heightAnchor.constraint(equalToConstant: 24).isActive = true
        headerTitleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        headerTitleLabel.textColor = .labelColor
        headerSubtitleLabel.font = .systemFont(ofSize: 12)
        headerSubtitleLabel.textColor = .secondaryLabelColor
        headerSubtitleLabel.lineBreakMode = .byTruncatingTail

        let titleColumn = NSStackView(views: [headerTitleLabel, headerSubtitleLabel])
        titleColumn.orientation = .vertical
        titleColumn.alignment = .leading
        titleColumn.spacing = 2
        let row = UIComponentFactory.row([headerIconView, titleColumn], spacing: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    func buildFooterBar() -> NSView {
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let buttonsRow = buildButtonsRow()
        buttonsRow.translatesAutoresizingMaskIntoConstraints = false
        buttonsRow.setContentHuggingPriority(.required, for: .horizontal)
        buttonsRow.setContentCompressionResistancePriority(.required, for: .horizontal)

        footer.addSubview(statusLabel)
        footer.addSubview(buttonsRow)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: buttonsRow.leadingAnchor, constant: -14),
            statusLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            buttonsRow.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -20),
            buttonsRow.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
        return footer
    }

    func buildButtonsRow() -> NSStackView {
        let resetButton = NSButton(
            title: L10n.tr("settings.button.reset"),
            target: self,
            action: #selector(resetClicked)
        )
        UIComponentFactory.styleRoundedButton(resetButton)
        let saveButton = NSButton(title: L10n.tr("settings.button.save"), target: self, action: #selector(saveClicked))
        UIComponentFactory.styleRoundedButton(saveButton)
        saveButton.bezelColor = .controlAccentColor
        saveButton.keyEquivalent = "\r"
        return UIComponentFactory.row([resetButton, saveButton], spacing: 10)
    }
}
