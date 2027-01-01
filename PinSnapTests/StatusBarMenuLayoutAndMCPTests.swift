import AppKit
@testable import PinSnap
import Testing

@MainActor
struct StatusBarMenuLayoutAndMCPTests {
    @Test("Idle menu stays compact with max 2-level hierarchy and manual autoenablesItems disabled everywhere")
    func idleLayoutDepthAndAutoEnableInvariants() throws {
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [:],
                permissionGranted: true,
                hasActiveSession: false,
                currentVersion: "0.7.0"
            )
        }
        controller.refreshMenu()
        let menu = try #require(controller.statusItem.menu)
        #expect(!menu.autoenablesItems)

        let visibleItems = menu.items.filter { !$0.isHidden }
        let visibleActions = visibleItems.filter { !$0.isSeparatorItem }
        let visibleSeparators = visibleItems.filter(\.isSeparatorItem)
        #expect(visibleActions.count == 11)
        #expect(visibleSeparators.count == 2)
        #expect(!visibleItems[0].isSeparatorItem)

        for item in menu.items {
            guard let submenu = item.submenu else { continue }
            #expect(!submenu.autoenablesItems, "Submenu \(item.title) must disable autoenablesItems")
            for child in submenu.items {
                #expect(child.submenu == nil, "Menu depth must not exceed 2 levels under \(item.title)")
            }
        }
    }

    @Test("Dynamic top items and separator appear only when active and disable delayed presets during countdown")
    func dynamicTopItemsAndCountdownDisable() throws {
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        var state = StatusMenuState(
            shortcuts: [:],
            permissionGranted: true,
            hasActiveSession: false,
            currentVersion: "0.7.0"
        )
        controller.stateProvider = { state }
        controller.refreshMenu()
        let menu = try #require(controller.statusItem.menu)

        let stopItem = try #require(menu.items.first { $0.title == L10n.tr("menu.stopRecording") })
        let cancelItem = try #require(menu.items.first { $0.title == L10n.tr("menu.cancelCapture") })
        let cancelDelayItem = try #require(menu.items.first { $0.title == L10n.tr("menu.delayedCapture.cancel") })
        let moreCaptureItem = try #require(menu.items.first { $0.title == L10n.tr("menu.moreCapture") })
        let moreCaptureSubmenu = try #require(moreCaptureItem.submenu)

        #expect(stopItem.isHidden && cancelItem.isHidden && cancelDelayItem.isHidden)
        #expect(menu.items.filter { !$0.isHidden && $0.isSeparatorItem }.count == 2)

        state.isOCRInProgress = true
        controller.refreshMenu()
        menu.update()
        #expect(!cancelItem.isHidden && cancelItem.isEnabled)
        #expect(cancelItem.title == L10n.tr("menu.cancelOCR"))
        #expect(menu.items.filter { !$0.isHidden && $0.isSeparatorItem }.count == 3)

        state.isOCRInProgress = false
        state.isDelayedCaptureCountingDown = true
        controller.refreshMenu()
        menu.update()
        moreCaptureSubmenu.update()
        #expect(cancelItem.isHidden && !cancelDelayItem.isHidden && cancelDelayItem.isEnabled)
        let delayItems = moreCaptureSubmenu.items.prefix(4)
        #expect(delayItems.allSatisfy { !$0.isEnabled })

        state.isDelayedCaptureCountingDown = false
        controller.refreshMenu()
        moreCaptureSubmenu.update()
        #expect(cancelDelayItem.isHidden)
        #expect(delayItems.allSatisfy { $0.isEnabled })
        #expect(menu.items.filter { !$0.isHidden && $0.isSeparatorItem }.count == 2)
    }

    @Test("MCP submenu enforces full enabled x runtime state matrix, preserves disabled states, and dispatches")
    func mcpSubmenuStateMatrixAndDispatch() throws {
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        var state = StatusMenuState(
            shortcuts: [:],
            permissionGranted: true,
            hasActiveSession: false,
            mcpServerEnabled: false,
            mcpServerState: .stopped,
            mcpConfiguredPort: 43789
        )
        controller.stateProvider = { state }
        controller.refreshMenu()

        let menu = try #require(controller.statusItem.menu)
        let mcpItem = controller.mcpMenuItem
        let submenu = try #require(mcpItem.submenu)
        let toggleItem = controller.mcpToggleItem
        let errorItem = controller.mcpErrorDetailItem
        let retryItem = controller.mcpRetryItem
        let copyItem = controller.mcpCopyConfigItem

        // 1. Off (.stopped, enabled: false) -> copy disabled even after submenu.update()
        menu.update()
        submenu.update()
        #expect(mcpItem.title == L10n.tr("menu.mcp.off"))
        #expect(toggleItem.state == .off && toggleItem.isEnabled)
        #expect(errorItem.isHidden && retryItem.isHidden && !copyItem.isEnabled)

        // 2. Startup transition (.stopped, enabled: true) -> Starting, copy disabled
        state.mcpServerEnabled = true
        state.mcpServerState = .stopped
        controller.refreshMenu()
        submenu.update()
        #expect(mcpItem.title == L10n.tr("menu.mcp.starting"))
        #expect(toggleItem.state == .on && !copyItem.isEnabled)

        // 3. Running (.running(43789), enabled: true) -> port shown, copy enabled
        state.mcpServerState = .running(port: 43789)
        controller.refreshMenu()
        submenu.update()
        #expect(mcpItem.title == L10n.format("menu.mcp.running", "43789"))
        #expect(toggleItem.state == .on && errorItem.isHidden && retryItem.isHidden && copyItem.isEnabled)

        // 4. Stopping transition (.running(43789), enabled: false) -> Stopping, copy disabled
        state.mcpServerEnabled = false
        controller.refreshMenu()
        submenu.update()
        #expect(mcpItem.title == L10n.tr("menu.mcp.stopping"))
        #expect(toggleItem.state == .off && !copyItem.isEnabled)

        // 5. Failed (.failed(.portInUse), enabled: true) -> toggle stays ON, error + retry visible, copy enabled
        state.mcpServerEnabled = true
        state.mcpServerState = .failed(.portInUse)
        controller.refreshMenu()
        submenu.update()
        #expect(mcpItem.title == L10n.tr("menu.mcp.error"))
        #expect(toggleItem.state == .on)
        #expect(!errorItem.isHidden && !errorItem.isEnabled && errorItem.title.contains("43789"))
        #expect(!retryItem.isHidden && retryItem.isEnabled)
        #expect(copyItem.isEnabled)

        // 6. Disabling from .failed shows Off (never "Stopping…") because no listener is active
        state.mcpServerEnabled = false
        controller.refreshMenu()
        submenu.update()
        #expect(mcpItem.title == L10n.tr("menu.mcp.off"))
        #expect(toggleItem.state == .off && errorItem.isHidden && retryItem.isHidden && !copyItem.isEnabled)
    }

    @Test("MCP submenu actions dispatch toggle, retry, copy-config, and open-settings callbacks")
    func mcpSubmenuActionDispatch() throws {
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [:],
                permissionGranted: true,
                hasActiveSession: false,
                mcpServerEnabled: true,
                mcpServerState: .failed(.portInUse),
                mcpConfiguredPort: 43789
            )
        }
        controller.refreshMenu()

        var toggleCalls = 0
        var retryCalls = 0
        var copyCalls = 0
        var settingsCalls = 0
        controller.onToggleMCPServer = { toggleCalls += 1 }
        controller.onRetryMCPServer = { retryCalls += 1 }
        controller.onCopyMCPConfig = { copyCalls += 1 }
        controller.onOpenMCPSettings = { settingsCalls += 1 }
        for item in [
            controller.mcpToggleItem,
            controller.mcpRetryItem,
            controller.mcpCopyConfigItem,
            controller.mcpOpenSettingsItem
        ] {
            let action = try #require(item.action)
            #expect(NSApp.sendAction(action, to: item.target, from: item))
        }
        #expect(toggleCalls == 1 && retryCalls == 1 && copyCalls == 1 && settingsCalls == 1)
    }

    @Test("Switching app language refreshes all submenu parent and child titles including presets")
    func liveLanguageSwitchRefreshesAllSubmenus() throws {
        let previous = L10n.overrideLanguage
        defer { L10n.overrideLanguage = previous }

        L10n.overrideLanguage = .zhHans
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [:],
                permissionGranted: false,
                hasActiveSession: false,
                currentVersion: "0.7.0",
                mcpServerEnabled: false,
                mcpServerState: .stopped
            )
        }
        controller.refreshMenu()
        let menu = try #require(controller.statusItem.menu)

        L10n.overrideLanguage = .en
        controller.refreshMenu()

        let moreCapture = try #require(menu.items.first { $0.title == L10n.tr("menu.moreCapture", language: .en) })
        let moreSubmenu = try #require(moreCapture.submenu)
        #expect(moreSubmenu.items.contains { $0.title == L10n.format("menu.delayedCapture.seconds", 5) })
        #expect(controller.mcpMenuItem.title == L10n.tr("menu.mcp.off", language: .en))
        #expect(controller.mcpCopyConfigItem.title == L10n.tr("menu.mcp.copyConfig", language: .en))
        #expect(controller.recordingExportMenuItem.title == L10n.tr("menu.recordingExport", language: .en))
        #expect(controller.exportLastRecordingGIFItem.title == L10n.tr("menu.exportLastRecordingGIF", language: .en))
    }

    @Test("AppDelegate menu toggle and retry persist MCP prefs, refresh tray, and clear stale Settings error/port")
    func appDelegateMCPMenuToggleAndRetryEndToEnd() throws {
        let suite = "PinSnapTests.MCPMenuSync.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let appDelegate = AppDelegate()
        appDelegate.mcpPreferencesStore = MCPPreferencesStore(defaults: defaults)
        appDelegate.mcpPreferencesStore.save(MCPPreferences(enabled: true, port: 45123))

        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        appDelegate.statusBarController = controller
        controller.stateProvider = { [weak appDelegate] in
            appDelegate?.currentMenuState() ?? StatusMenuState(
                shortcuts: [:],
                permissionGranted: true,
                hasActiveSession: false
            )
        }

        let saveStore = SavePreferencesStore(defaults: defaults)
        let settingsController = ShortcutSettingsWindowController(
            snapshot: AppSettingsSnapshot(
                shortcuts: [:],
                ignoredBundleIDs: [],
                copyAsFileEnabled: false,
                mcpServerEnabled: true,
                mcpServerPort: 45123
            ),
            savePreferencesStore: saveStore,
            initialTab: .mcp,
            onApply: { _ in true }
        )
        defer { settingsController.close() }
        appDelegate.shortcutSettingsController = settingsController

        // Enter failed state with uncommitted invalid port in Settings.
        appDelegate.applyMCPStatusSnapshot(
            MCPControllerStatusSnapshot(state: .failed(.portInUse), configuredPort: 45123),
            screenRecordingGranted: true
        )
        settingsController.mcpTabView.portField.stringValue = "80"
        _ = settingsController.mcpTabView.validatePort(showError: true)
        #expect(!settingsController.mcpTabView.retryButton.isHidden)
        #expect(!settingsController.mcpTabView.portErrorLabel.isHidden)
        #expect(controller.mcpMenuItem.title == L10n.tr("menu.mcp.error"))

        // Retry from menu clears red error + invalid port in Settings and transitions tray to Starting.
        appDelegate.retryMCPServerFromUserClick()
        #expect(appDelegate.mcpPreferencesStore.load() == MCPPreferences(enabled: true, port: 45123))
        #expect(settingsController.mcpTabView.mcpServerPort == 45123)
        #expect(settingsController.mcpTabView.portErrorLabel.isHidden)
        #expect(settingsController.mcpTabView.retryButton.isHidden)
        #expect(settingsController.mcpTabView.mcpStatusText == L10n.tr("settings.mcp.statusStarting"))
        #expect(controller.mcpMenuItem.title == L10n.tr("menu.mcp.starting"))

        // Toggle OFF from menu persists disabled state and syncs Settings + tray.
        appDelegate.applyMCPStatusSnapshot(
            MCPControllerStatusSnapshot(state: .failed(.bindFailed), configuredPort: 45123),
            screenRecordingGranted: true
        )
        appDelegate.toggleMCPServerFromMenu()
        #expect(appDelegate.mcpPreferencesStore.load() == MCPPreferences(enabled: false, port: 45123))
        #expect(!settingsController.mcpTabView.mcpServerEnabled)
        #expect(controller.mcpMenuItem.title == L10n.tr("menu.mcp.off"))
        #expect(appDelegate.cachedMCPStatusSnapshot.state == .stopped)

        // Toggle ON from menu persists enabled state and moves tray to Starting.
        appDelegate.toggleMCPServerFromMenu()
        #expect(appDelegate.mcpPreferencesStore.load() == MCPPreferences(enabled: true, port: 45123))
        #expect(settingsController.mcpTabView.mcpServerEnabled)
        #expect(controller.mcpMenuItem.title == L10n.tr("menu.mcp.starting"))
    }
}
