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
    var savePreferences: SavePreferences = .default
    var defaultDirectoryChange: SaveDirectoryChange = .unchanged
    var appLanguage: AppLanguage = .system
    var whiteboardPreferences: WhiteboardPreferences = .default
}

enum SettingsTab: String, CaseIterable {
    case general
    case capturePin
    case save
    case shortcuts

    var title: String {
        switch self {
        case .general: L10n.tr("settings.tab.general", fallback: "通用")
        case .capturePin: L10n.tr("settings.tab.capturePin", fallback: "截图与贴图")
        case .save: L10n.tr("settings.tab.save", fallback: "保存与导出")
        case .shortcuts: L10n.tr("settings.tab.shortcuts", fallback: "快捷键")
        }
    }
}

@MainActor
final class ShortcutSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let tabView = NSTabView()
    private let generalTabView: SettingsGeneralTabView
    private let capturePinTabView = SettingsCapturePinTabView()
    let saveTabView: SettingsSaveTabView
    private let shortcutsTabView: SettingsShortcutsTabView
    private let statusLabel = NSTextField(wrappingLabelWithString: "")

    private var onApplySnapshot: ((AppSettingsSnapshot) -> Bool)?
    var onRecordingStateChanged: ((Bool) -> Void)?
    var onClose: (() -> Void)?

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
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 520),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("settings.window.title", fallback: "偏好设置")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        applySnapshotToViews(snapshot)
        buildContent(initialTab: initialTab)
        window.center()
    }

    /// 兼容既有调用方与测试的便利构造器（默认切至“快捷键”Tab）。
    convenience init(
        shortcuts: [HotKeyAction: HotKeyShortcut],
        ignoredBundleIDs: [String],
        copyAsFileEnabled: Bool,
        onApply: @escaping ([HotKeyAction: HotKeyShortcut], [String], Bool) -> Bool
    ) {
        let snapshot = AppSettingsSnapshot(
            shortcuts: shortcuts,
            ignoredBundleIDs: ignoredBundleIDs,
            copyAsFileEnabled: copyAsFileEnabled
        )
        self.init(
            snapshot: snapshot,
            launchAtLoginService: PassiveLaunchAtLoginService(),
            savePreferencesStore: SavePreferencesStore(
                defaults: UserDefaults(suiteName: "io.github.solarisbytes.PinSnap.compat.\(UUID().uuidString)")
                    ?? .standard
            ),
            initialTab: .shortcuts,
            onApply: { updated in
                onApply(updated.shortcuts, updated.ignoredBundleIDs, updated.copyAsFileEnabled)
            }
        )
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
        if let item = tabView.tabViewItems.first(where: { ($0.identifier as? String) == tab.rawValue }) {
            tabView.selectTabViewItem(item)
        }
    }

    func reload(snapshot: AppSettingsSnapshot) {
        shortcutsTabView.cancelAllRecording()
        applySnapshotToViews(snapshot)
        window?.title = L10n.tr("settings.window.title", fallback: "偏好设置")
        for item in tabView.tabViewItems {
            guard let raw = item.identifier as? String, let tab = SettingsTab(rawValue: raw) else { continue }
            item.label = tab.title
        }
        generalTabView.refreshLaunchAtLoginState()
        statusLabel.stringValue = ""
    }

    func reload(
        shortcuts: [HotKeyAction: HotKeyShortcut],
        ignoredBundleIDs: [String],
        copyAsFileEnabled: Bool
    ) {
        reload(snapshot: AppSettingsSnapshot(
            shortcuts: shortcuts,
            ignoredBundleIDs: ignoredBundleIDs,
            copyAsFileEnabled: copyAsFileEnabled
        ))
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
        capturePinTabView.delayedCaptureSeconds = snapshot.delayedCaptureSeconds
        capturePinTabView.defaultPinShadowEnabled = snapshot.defaultPinShadowEnabled
        capturePinTabView.whiteboardPreferences = snapshot.whiteboardPreferences
        capturePinTabView.ignoredBundleIDs = snapshot.ignoredBundleIDs
        saveTabView.preferences = snapshot.savePreferences
        shortcutsTabView.reload(shortcuts: snapshot.shortcuts)
    }

    private func buildContent(initialTab: SettingsTab) {
        guard let contentView = window?.contentView else { return }
        tabView.translatesAutoresizingMaskIntoConstraints = false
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

        contentView.addSubview(tabView)
        contentView.addSubview(statusLabel)
        contentView.addSubview(buttonsRow)

        NSLayoutConstraint.activate([
            tabView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            tabView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            tabView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            tabView.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            statusLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            statusLabel.bottomAnchor.constraint(equalTo: buttonsRow.topAnchor, constant: -8),
            buttonsRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            buttonsRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    private func addTab(_ tab: SettingsTab, view: NSView) {
        let item = NSTabViewItem(identifier: tab.rawValue)
        item.label = tab.title
        item.view = view
        tabView.addTabViewItem(item)
    }

    private func buildButtonsRow() -> NSStackView {
        let resetButton = NSButton(
            title: L10n.tr("settings.button.reset", fallback: "恢复默认"),
            target: self,
            action: #selector(resetClicked(_:))
        )
        resetButton.bezelStyle = .rounded

        let saveButton = NSButton(
            title: L10n.tr("settings.button.save", fallback: "保存"),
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
            savePreferences: defaultSave,
            appLanguage: .system,
            whiteboardPreferences: .default
        ))
    }

    @objc
    private func saveClicked(_: NSButton) {
        guard let onApplySnapshot else { return }
        shortcutsTabView.cancelAllRecording()
        let shortcuts = shortcutsTabView.currentShortcuts()
        if let conflict = ShortcutStore.findConflict(in: shortcuts) {
            let alert = NSAlert()
            alert.messageText = "快捷键重复"
            alert.informativeText = "“\(conflict.0.title)”与“\(conflict.1.title)”的快捷键不能相同，请选择不同的按键。"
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
            savePreferences: saveTabView.preferences,
            defaultDirectoryChange: saveTabView.directoryChange,
            appLanguage: generalTabView.appLanguage,
            whiteboardPreferences: capturePinTabView.whiteboardPreferences
        )
        if onApplySnapshot(snapshot) {
            close()
        }
    }
}

@MainActor
private final class PassiveLaunchAtLoginService: LaunchAtLoginProviding {
    var state: LaunchAtLoginState { .disabled }
    func setEnabled(_: Bool) throws -> LaunchAtLoginState { .disabled }
    func openLoginItemsSettings() {}
}
