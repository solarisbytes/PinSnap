import AppKit

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private static let delayedCapturePresets = [3, 5, 10]

    // Hold a strong reference to the status item so the icon is not deallocated.
    let statusItem: NSStatusItem
    private let menu = UIComponentFactory.autoMenu()
    let toastController = StatusToastController()
    var tooltipResetWorkItem: DispatchWorkItem?
    var persistentToolTip: String?
    var baseToolTip = L10n.tr("app.defaultTooltip")

    // Dynamic top section (hidden when idle).
    private let stopRecordingItem = UIComponentFactory.menuItem(title: L10n.tr("menu.stopRecording"))
    private let cancelCaptureItem = UIComponentFactory.menuItem(title: L10n.tr("menu.cancelCapture"))
    private let cancelDelayedCaptureItem = UIComponentFactory.menuItem(
        title: L10n.tr("menu.delayedCapture.cancel")
    )
    private let permissionWarningItem = UIComponentFactory.menuItem(title: "")
    private let warningOpenSettingsItem = UIComponentFactory.menuItem(title: "")
    private let warningCheckPermissionItem = UIComponentFactory.menuItem(title: "")
    private let dynamicSectionSeparator = NSMenuItem.separator()

    // Group 1: Core capture & creation.
    private let captureItem = UIComponentFactory.menuItem(title: "")
    private let captureOCRItem = UIComponentFactory.menuItem(title: "")
    private let pinItem = UIComponentFactory.menuItem(title: "")
    private let moreCaptureMenuItem = UIComponentFactory.menuItem(title: L10n.tr("menu.moreCapture"))
    private let delayedCaptureDefaultItem = UIComponentFactory.menuItem(title: "")
    private let delayedCapturePresetItems: [(seconds: Int, item: NSMenuItem)]
    private let recaptureCopyItem = UIComponentFactory.menuItem(title: "")
    private let recapturePinItem = UIComponentFactory.menuItem(title: "")
    let recordingExportMenuItem = UIComponentFactory.menuItem(title: L10n.tr("menu.recordingExport"))
    let recordScreenItem = UIComponentFactory.menuItem(title: L10n.tr("menu.recordScreen"))
    let recordCursorItem = UIComponentFactory.menuItem(title: L10n.tr("menu.recordCursor"))
    let exportLastRecordingGIFItem = UIComponentFactory.menuItem(
        title: L10n.tr("menu.exportLastRecordingGIF")
    )
    let chooseVideoForGIFItem = UIComponentFactory.menuItem(
        title: L10n.tr("menu.chooseVideoForGIF")
    )
    private let newCreationMenuItem = UIComponentFactory.menuItem(title: L10n.tr("menu.new"))
    private let whiteboardItem = UIComponentFactory.menuItem(title: "")
    private let codeCardItem = UIComponentFactory.menuItem(title: "")

    // Group 2: Management & MCP.
    private let pinsMenuItem = UIComponentFactory.menuItem(title: L10n.tr("menu.pins"))
    let togglePinsVisibilityItem = UIComponentFactory.menuItem(title: "")
    let reopenClosedPinItem = UIComponentFactory.menuItem(title: "")
    let restoreMouseItem = UIComponentFactory.menuItem(title: L10n.tr("menu.pins.restoreMouse"))
    let closeAllPinsItem = UIComponentFactory.menuItem(title: L10n.tr("menu.pins.closeAll"))
    let mcpMenuItem = UIComponentFactory.menuItem(title: "")
    let mcpToggleItem = UIComponentFactory.menuItem(title: L10n.tr("menu.mcp.enable"))
    let mcpErrorDetailItem = UIComponentFactory.menuItem(title: "")
    let mcpRetryItem = UIComponentFactory.menuItem(title: L10n.tr("menu.mcp.retry"))
    let mcpCopyConfigItem = UIComponentFactory.menuItem(title: L10n.tr("menu.mcp.copyConfig"))
    let mcpOpenSettingsItem = UIComponentFactory.menuItem(title: L10n.tr("menu.mcp.settings"))

    // Group 3: App, updates & quit.
    private let shortcutSettingsItem = UIComponentFactory.menuItem(title: "", keyEquivalent: ",")
    private let updateAvailableItem = UIComponentFactory.menuItem(title: "")
    private let aboutMenuItem = UIComponentFactory.menuItem(title: "")
    private let currentVersionItem = UIComponentFactory.menuItem(title: "")
    private let checkForUpdatesItem = UIComponentFactory.menuItem(title: L10n.tr("menu.checkUpdates"))
    private let autoCheckUpdatesItem = UIComponentFactory.menuItem(
        title: L10n.tr("menu.autoCheckUpdates")
    )
    private let aboutPermissionStatusItem = UIComponentFactory.menuItem(title: "")
    private let aboutOpenSettingsItem = UIComponentFactory.menuItem(title: "")
    private let aboutCheckPermissionItem = UIComponentFactory.menuItem(title: "")
    private let quitItem = UIComponentFactory.menuItem(title: "", keyEquivalent: "q")

    var onCapture: (() -> Void)?
    var onDelayedCapture: ((Int?) -> Void)?
    var onCancelDelayedCapture: (() -> Void)?
    var onPin: (() -> Void)?
    var onOpenWhiteboard: (() -> Void)?
    var onOpenCodeCard: (() -> Void)?
    var onCaptureOCR: (() -> Void)?
    var onRecaptureCopy: (() -> Void)?
    var onRecapturePin: (() -> Void)?
    var onCancelCapture: (() -> Void)?
    var onRecordScreen: (() -> Void)?
    var onStopRecording: (() -> Void)?
    var onToggleRecordCursor: (() -> Void)?
    var onExportLastRecordingGIF: (() -> Void)?
    var onChooseVideoForGIF: (() -> Void)?
    var onTogglePinsVisibility: (() -> Void)?
    var onReopenClosedPin: (() -> Void)?
    var onCloseAllPins: (() -> Void)?
    var onRestoreMouseEvents: (() -> Void)?
    var onDropExternalImageFiles: (([URL]) -> Void)?
    var onToggleMCPServer: (() -> Void)?
    var onRetryMCPServer: (() -> Void)?
    var onCopyMCPConfig: (() -> Void)?
    var onOpenMCPSettings: (() -> Void)?
    var onCheckForUpdates: (() -> Void)?
    var onToggleAutoCheckUpdates: (() -> Void)?
    var onShowAvailableUpdate: (() -> Void)?
    var onOpenShortcutSettings: (() -> Void)?
    var onOpenPermissionSettings: (() -> Void)?
    var onCheckPermission: (() -> Void)?
    var onQuit: (() -> Void)?
    var stateProvider: (() -> StatusMenuState)?
    var toastWindowNumber: Int? {
        toastController.windowNumber
    }

    var onToastWindowVisibilityChanged: (() -> Void)? {
        get { toastController.onWindowVisibilityChanged }
        set { toastController.onWindowVisibilityChanged = newValue }
    }

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        delayedCapturePresetItems = Self.delayedCapturePresets.map { seconds in
            (
                seconds: seconds,
                item: UIComponentFactory.menuItem(
                    title: L10n.format("menu.delayedCapture.seconds", seconds),
                    tag: seconds
                )
            )
        }
        let templateIcon = NSImage(named: NSImage.Name("MenuBarIcon"))
        templateIcon?.isTemplate = true
        super.init()

        if let button = statusItem.button {
            button.image = templateIcon
            button.image?.accessibilityDescription = "PinSnap"
            button.toolTip = baseToolTip
            let dropView = StatusBarDropTargetView(frame: button.bounds)
            dropView.autoresizingMask = [.width, .height]
            dropView.onDropFileURLs = { [weak self] urls in
                self?.onDropExternalImageFiles?(urls)
            }
            button.addSubview(dropView)
        }

        menu.delegate = self
        setupMenu()
        statusItem.menu = menu
        refreshMenu()
    }

    func refreshMenu() {
        guard let state = stateProvider?() else { return }
        refreshDynamicTopSection(state: state)
        refreshCaptureAndCreationItems(state: state)
        refreshRecordingExportMenuItems(state: state)
        refreshPinMenuItems(state: state)
        refreshMCPMenuItems(state: state)
        refreshAboutUpdateAndPermissionItems(state: state)
        shortcutSettingsItem.title = L10n.tr("menu.preferences")
        quitItem.title = L10n.tr("menu.quit")
        baseToolTip = Self.statusToolTip(currentVersion: state.currentVersion)
        if tooltipResetWorkItem == nil, persistentToolTip == nil {
            statusItem.button?.toolTip = baseToolTip
        }
    }

    func menuWillOpen(_: NSMenu) { refreshMenu() }
}

extension StatusBarController {
    func setupMenu() {
        setupDynamicTopItems()
        setupCoreCaptureAndCreationItems()
        menu.addItem(.separator())
        setupManagementAndMCPItems()
        menu.addItem(.separator())
        setupAppUpdateAndQuitItems()
    }

    private func setupDynamicTopItems() {
        stopRecordingItem.isHidden = true
        stopRecordingItem.isEnabled = false
        addMenuItem(stopRecordingItem, action: #selector(stopRecordingClicked))

        cancelCaptureItem.isHidden = true
        cancelCaptureItem.isEnabled = false
        addMenuItem(cancelCaptureItem, action: #selector(cancelCaptureClicked))

        cancelDelayedCaptureItem.isHidden = true
        cancelDelayedCaptureItem.isEnabled = false
        addMenuItem(cancelDelayedCaptureItem, action: #selector(cancelDelayedCaptureClicked))

        let warningSubmenu = UIComponentFactory.autoMenu()
        warningOpenSettingsItem.action = #selector(openPermissionSettingsClicked)
        warningOpenSettingsItem.target = self
        warningSubmenu.addItem(warningOpenSettingsItem)
        warningCheckPermissionItem.action = #selector(checkPermissionClicked)
        warningCheckPermissionItem.target = self
        warningSubmenu.addItem(warningCheckPermissionItem)
        permissionWarningItem.submenu = warningSubmenu
        permissionWarningItem.isHidden = true
        menu.addItem(permissionWarningItem)

        dynamicSectionSeparator.isHidden = true
        menu.addItem(dynamicSectionSeparator)
    }

    private func setupCoreCaptureAndCreationItems() {
        addMenuItem(captureItem, action: #selector(captureClicked))
        addMenuItem(captureOCRItem, action: #selector(captureOCRClicked))
        addMenuItem(pinItem, action: #selector(pinClicked))

        let moreCaptureSubmenu = UIComponentFactory.autoMenu()
        delayedCaptureDefaultItem.action = #selector(delayedCaptureDefaultClicked)
        delayedCaptureDefaultItem.target = self
        moreCaptureSubmenu.addItem(delayedCaptureDefaultItem)
        for preset in delayedCapturePresetItems {
            preset.item.action = #selector(delayedCapturePresetClicked(_:))
            preset.item.target = self
            moreCaptureSubmenu.addItem(preset.item)
        }
        moreCaptureSubmenu.addItem(.separator())
        recaptureCopyItem.action = #selector(recaptureCopyClicked)
        recaptureCopyItem.target = self
        moreCaptureSubmenu.addItem(recaptureCopyItem)
        recapturePinItem.action = #selector(recapturePinClicked)
        recapturePinItem.target = self
        moreCaptureSubmenu.addItem(recapturePinItem)
        moreCaptureMenuItem.submenu = moreCaptureSubmenu
        menu.addItem(moreCaptureMenuItem)

        menu.addItem(makeRecordingExportMenuItem())

        let newSubmenu = UIComponentFactory.autoMenu()
        whiteboardItem.action = #selector(whiteboardClicked)
        whiteboardItem.target = self
        newSubmenu.addItem(whiteboardItem)
        codeCardItem.action = #selector(codeCardClicked)
        codeCardItem.target = self
        newSubmenu.addItem(codeCardItem)
        newCreationMenuItem.submenu = newSubmenu
        menu.addItem(newCreationMenuItem)
    }

    private func setupManagementAndMCPItems() {
        let pinsSubmenu = UIComponentFactory.autoMenu()
        for (item, action) in [
            (togglePinsVisibilityItem, #selector(togglePinsVisibilityClicked)),
            (reopenClosedPinItem, #selector(reopenClosedPinClicked)),
            (restoreMouseItem, #selector(restoreMouseClicked))
        ] {
            item.action = action
            item.target = self
            pinsSubmenu.addItem(item)
        }
        pinsSubmenu.addItem(.separator())
        closeAllPinsItem.action = #selector(closeAllPinsClicked)
        closeAllPinsItem.target = self
        pinsSubmenu.addItem(closeAllPinsItem)
        pinsMenuItem.submenu = pinsSubmenu
        menu.addItem(pinsMenuItem)

        menu.addItem(makeMCPMenuItem())
    }

    private func setupAppUpdateAndQuitItems() {
        shortcutSettingsItem.action = #selector(shortcutSettingsClicked)
        shortcutSettingsItem.keyEquivalentModifierMask = [.command]
        shortcutSettingsItem.target = self
        menu.addItem(shortcutSettingsItem)

        updateAvailableItem.isHidden = true
        addMenuItem(updateAvailableItem, action: #selector(showAvailableUpdateClicked))

        let aboutSubmenu = UIComponentFactory.autoMenu()
        currentVersionItem.isEnabled = false
        aboutSubmenu.addItem(currentVersionItem)
        checkForUpdatesItem.action = #selector(checkForUpdatesClicked)
        checkForUpdatesItem.target = self
        aboutSubmenu.addItem(checkForUpdatesItem)
        autoCheckUpdatesItem.action = #selector(toggleAutoCheckUpdatesClicked)
        autoCheckUpdatesItem.target = self
        aboutSubmenu.addItem(autoCheckUpdatesItem)
        aboutSubmenu.addItem(.separator())
        aboutPermissionStatusItem.isEnabled = false
        aboutSubmenu.addItem(aboutPermissionStatusItem)
        aboutOpenSettingsItem.action = #selector(openPermissionSettingsClicked)
        aboutOpenSettingsItem.target = self
        aboutSubmenu.addItem(aboutOpenSettingsItem)
        aboutCheckPermissionItem.action = #selector(checkPermissionClicked)
        aboutCheckPermissionItem.target = self
        aboutSubmenu.addItem(aboutCheckPermissionItem)
        aboutMenuItem.submenu = aboutSubmenu
        menu.addItem(aboutMenuItem)

        quitItem.action = #selector(quitClicked)
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func refreshDynamicTopSection(state: StatusMenuState) {
        stopRecordingItem.title = L10n.tr("menu.stopRecording")
        stopRecordingItem.isHidden = !state.isRecordingActive
        stopRecordingItem.isEnabled = state.isRecordingActive

        if !state.hasActiveSession, state.isOCRInProgress {
            cancelCaptureItem.title = L10n.tr("menu.cancelOCR")
            cancelCaptureItem.isHidden = false
            cancelCaptureItem.isEnabled = true
        } else if state.hasActiveSession {
            cancelCaptureItem.title = L10n.tr("menu.cancelCapture")
            cancelCaptureItem.isHidden = false
            cancelCaptureItem.isEnabled = true
        } else {
            cancelCaptureItem.title = L10n.tr("menu.cancelCapture")
            cancelCaptureItem.isHidden = true
            cancelCaptureItem.isEnabled = false
        }

        cancelDelayedCaptureItem.title = L10n.tr("menu.delayedCapture.cancel")
        cancelDelayedCaptureItem.isHidden = !state.isDelayedCaptureCountingDown
        cancelDelayedCaptureItem.isEnabled = state.isDelayedCaptureCountingDown

        permissionWarningItem.title = L10n.tr("menu.permission.denied")
        permissionWarningItem.isHidden = state.permissionGranted
        warningOpenSettingsItem.title = L10n.tr("menu.permission.openSettings")
        warningCheckPermissionItem.title = L10n.tr("menu.permission.recheck")

        let hasDynamicItems = !stopRecordingItem.isHidden
            || !cancelCaptureItem.isHidden
            || !cancelDelayedCaptureItem.isHidden
            || !permissionWarningItem.isHidden
        dynamicSectionSeparator.isHidden = !hasDynamicItems
    }

    private func refreshCaptureAndCreationItems(state: StatusMenuState) {
        captureItem.title = menuTitle(base: L10n.tr("menu.capture"), action: .capture, state: state)
        captureOCRItem.title = menuTitle(
            base: L10n.tr("menu.captureOCR"),
            action: .captureOCR,
            state: state
        )
        pinItem.title = menuTitle(base: L10n.tr("menu.pin"), action: .pin, state: state)

        moreCaptureMenuItem.title = L10n.tr("menu.moreCapture")
        let delayBase = L10n.format("menu.delayedCapture", state.delayedCaptureSeconds)
        delayedCaptureDefaultItem.title = menuTitle(base: delayBase, action: .delayedCapture, state: state)
        delayedCaptureDefaultItem.isEnabled = !state.isDelayedCaptureCountingDown
        for preset in delayedCapturePresetItems {
            preset.item.title = L10n.format("menu.delayedCapture.seconds", preset.seconds)
            preset.item.isEnabled = !state.isDelayedCaptureCountingDown
        }
        recaptureCopyItem.title = menuTitle(
            base: L10n.tr("menu.recaptureCopy"),
            action: .captureLastRegionCopy,
            state: state
        )
        recapturePinItem.title = menuTitle(
            base: L10n.tr("menu.recapturePin"),
            action: .captureLastRegionPin,
            state: state
        )

        newCreationMenuItem.title = L10n.tr("menu.new")
        whiteboardItem.title = menuTitle(
            base: L10n.tr("menu.whiteboard"),
            action: .openWhiteboard,
            state: state
        )
        let codeCardBase = state.hasClipboardTextForCodeCard
            ? L10n.tr("menu.codeCard.clipboard")
            : L10n.tr("menu.codeCard")
        codeCardItem.title = menuTitle(base: codeCardBase, action: .openCodeCard, state: state)
    }

    private func refreshAboutUpdateAndPermissionItems(state: StatusMenuState) {
        aboutMenuItem.title = Self.aboutMenuTitle(currentVersion: state.currentVersion)
        autoCheckUpdatesItem.title = L10n.tr("menu.autoCheckUpdates")
        autoCheckUpdatesItem.state = state.autoCheckUpdatesEnabled ? .on : .off
        autoCheckUpdatesItem.isEnabled = !state.isUpdateInstalling
        checkForUpdatesItem.title = state.isCheckingUpdate
            ? L10n.tr("menu.checkingUpdates")
            : L10n.tr("menu.checkUpdates")
        checkForUpdatesItem.isEnabled = !state.isCheckingUpdate && !state.isUpdateInstalling
        currentVersionItem.title = Self.versionMenuTitle(
            currentVersion: state.currentVersion,
            availableUpdateVersion: state.availableUpdateVersion
        )
        updateAvailableItem.isHidden = state.availableUpdateVersion == nil
        updateAvailableItem.isEnabled = !state.isUpdateInstalling
        if let version = state.availableUpdateVersion {
            updateAvailableItem.attributedTitle = NSAttributedString(
                string: Self.updateAvailableMenuTitle(version: version),
                attributes: [.font: NSFont.boldSystemFont(ofSize: 13)]
            )
        } else {
            updateAvailableItem.attributedTitle = nil
        }

        aboutPermissionStatusItem.title = state.permissionGranted
            ? L10n.tr("menu.permission.granted")
            : L10n.tr("menu.permission.denied")
        aboutOpenSettingsItem.title = L10n.tr("menu.permission.openSettings")
        aboutCheckPermissionItem.title = L10n.tr("menu.permission.recheck")
    }

    private func addMenuItem(_ item: NSMenuItem, action: Selector) {
        item.action = action
        item.target = self
        menu.addItem(item)
    }

    func menuTitle(base: String, action: HotKeyAction, state: StatusMenuState) -> String {
        guard let shortcut = state.shortcuts[action] else { return base }
        return "\(base) (\(shortcut.displayString))"
    }

    func refreshPinMenuItems(state: StatusMenuState) {
        pinsMenuItem.title = state.pinCount > 0
            ? L10n.format("menu.pins.count", state.pinCount)
            : L10n.tr("menu.pins")
        let visibilityBase = state.arePinsHidden
            ? L10n.tr("menu.pins.showAll")
            : L10n.tr("menu.pins.hideAll")
        togglePinsVisibilityItem.title = menuTitle(base: visibilityBase, action: .togglePinsVisibility, state: state)
        togglePinsVisibilityItem.isEnabled = state.pinCount > 0
        let reopenBase = L10n.tr("menu.pins.reopen")
        reopenClosedPinItem.title = menuTitle(base: reopenBase, action: .reopenLastClosedPin, state: state)
        reopenClosedPinItem.isEnabled = state.canReopenClosedPin
        closeAllPinsItem.title = state.pinCount > 0
            ? L10n.format("menu.pins.closeAll.count", state.pinCount)
            : L10n.tr("menu.pins.closeAll")
        closeAllPinsItem.isEnabled = state.pinCount > 0
        let restoreBase = state.mouseTransparentCount > 0
            ? L10n.format("menu.pins.restoreMouse.count", state.mouseTransparentCount)
            : L10n.tr("menu.pins.restoreMouse")
        restoreMouseItem.title = menuTitle(base: restoreBase, action: .restoreAllMouseEvents, state: state)
    }

    @objc
    private func captureClicked() { onCapture?() }
    @objc
    private func delayedCaptureDefaultClicked() { onDelayedCapture?(nil) }
    @objc
    private func delayedCapturePresetClicked(_ sender: NSMenuItem) { onDelayedCapture?(sender.tag) }
    @objc
    private func cancelDelayedCaptureClicked() { onCancelDelayedCapture?() }
    @objc
    private func pinClicked() { onPin?() }
    @objc
    private func whiteboardClicked() { onOpenWhiteboard?() }
    @objc
    private func codeCardClicked() { onOpenCodeCard?() }
    @objc
    private func captureOCRClicked() { onCaptureOCR?() }
    @objc
    private func recaptureCopyClicked() { onRecaptureCopy?() }
    @objc
    private func recapturePinClicked() { onRecapturePin?() }
    @objc
    private func cancelCaptureClicked() { onCancelCapture?() }
    @objc
    private func stopRecordingClicked() { onStopRecording?() }
    @objc
    private func togglePinsVisibilityClicked() { onTogglePinsVisibility?() }
    @objc
    private func reopenClosedPinClicked() { onReopenClosedPin?() }
    @objc
    private func closeAllPinsClicked() { onCloseAllPins?() }
    @objc
    private func restoreMouseClicked() { onRestoreMouseEvents?() }
    @objc
    private func checkForUpdatesClicked() { onCheckForUpdates?() }
    @objc
    private func toggleAutoCheckUpdatesClicked() { onToggleAutoCheckUpdates?() }
    @objc
    private func showAvailableUpdateClicked() { onShowAvailableUpdate?() }
    @objc
    private func shortcutSettingsClicked() { onOpenShortcutSettings?() }
    @objc
    private func openPermissionSettingsClicked() { onOpenPermissionSettings?() }
    @objc
    private func checkPermissionClicked() { onCheckPermission?() }
    @objc
    private func quitClicked() { onQuit?() }
}
