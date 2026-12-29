import AppKit

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    // Hold a strong reference to the status item so the icon is not deallocated.
    let statusItem: NSStatusItem
    private let menu = NSMenu()
    let toastController = StatusToastController()
    var tooltipResetWorkItem: DispatchWorkItem?
    var persistentToolTip: String?
    var baseToolTip = L10n.tr("app.defaultTooltip")

    private let captureItem = NSMenuItem()
    private let delayedCaptureItem = NSMenuItem()
    private let pinItem = NSMenuItem()
    private let whiteboardItem = NSMenuItem()
    private let codeCardItem = NSMenuItem()
    private let captureOCRItem = NSMenuItem()
    private let recaptureCopyItem = NSMenuItem()
    private let recapturePinItem = NSMenuItem()
    private let cancelCaptureItem = NSMenuItem(title: L10n.tr("menu.cancelCapture"), action: nil, keyEquivalent: "")
    private let recordScreenItem = NSMenuItem(title: L10n.tr("menu.recordScreen"), action: nil, keyEquivalent: "")
    private let stopRecordingItem = NSMenuItem(title: L10n.tr("menu.stopRecording"), action: nil, keyEquivalent: "")
    private let recordCursorItem = NSMenuItem(title: L10n.tr("menu.recordCursor"), action: nil, keyEquivalent: "")
    private let togglePinsVisibilityItem = NSMenuItem()
    private let reopenClosedPinItem = NSMenuItem()
    private let closeAllPinsItem = NSMenuItem(title: L10n.tr("menu.pins.closeAll"), action: nil, keyEquivalent: "")
    private let restoreMouseItem = NSMenuItem(title: L10n.tr("menu.pins.restoreMouse"), action: nil, keyEquivalent: "")
    private let magnifierItem = NSMenuItem(title: L10n.tr("menu.magnifier"), action: nil, keyEquivalent: "")
    private let snappingItem = NSMenuItem(title: L10n.tr("menu.snapping"), action: nil, keyEquivalent: "")
    private let copyAsFileItem = NSMenuItem(title: L10n.tr("menu.copyAsFile"), action: nil, keyEquivalent: "")
    private let updateAvailableItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let currentVersionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let checkForUpdatesItem = NSMenuItem(title: L10n.tr("menu.checkUpdates"), action: nil, keyEquivalent: "")
    private let autoCheckUpdatesItem = NSMenuItem(
        title: L10n.tr("menu.autoCheckUpdates"),
        action: nil,
        keyEquivalent: ""
    )
    private let permissionStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let shortcutSettingsItem = NSMenuItem(title: "", action: nil, keyEquivalent: ",")
    private let openSettingsItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let checkPermissionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "", action: nil, keyEquivalent: "q")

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
    var onTogglePinsVisibility: (() -> Void)?
    var onReopenClosedPin: (() -> Void)?
    var onCloseAllPins: (() -> Void)?
    var onRestoreMouseEvents: (() -> Void)?
    var onDropExternalImageFiles: (([URL]) -> Void)?
    var onToggleMagnifier: (() -> Void)?
    var onToggleWindowSnapping: (() -> Void)?
    var onToggleCopyAsFile: (() -> Void)?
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
        refreshCaptureMenuItems(state: state)
        refreshPinMenuItems(state: state)
        magnifierItem.state = state.magnifierEnabled ? .on : .off
        snappingItem.state = state.windowSnappingEnabled ? .on : .off
        copyAsFileItem.state = state.copyAsFileEnabled ? .on : .off
        refreshLocalizedPreferenceTitles()
        refreshUpdateMenuItems(state: state)
        baseToolTip = Self.statusToolTip(currentVersion: state.currentVersion)
        if tooltipResetWorkItem == nil, persistentToolTip == nil {
            statusItem.button?.toolTip = baseToolTip
        }
        permissionStatusItem.title = state.permissionGranted
            ? L10n.tr("menu.permission.granted")
            : L10n.tr("menu.permission.denied")
    }

    private func refreshLocalizedPreferenceTitles() {
        magnifierItem.title = L10n.tr("menu.magnifier")
        snappingItem.title = L10n.tr("menu.snapping")
        copyAsFileItem.title = L10n.tr("menu.copyAsFile")
        shortcutSettingsItem.title = L10n.tr("menu.preferences")
        autoCheckUpdatesItem.title = L10n.tr("menu.autoCheckUpdates")
        openSettingsItem.title = L10n.tr("menu.permission.openSettings")
        checkPermissionItem.title = L10n.tr("menu.permission.recheck")
        quitItem.title = L10n.tr("menu.quit")
    }

    private func refreshCaptureMenuItems(state: StatusMenuState) {
        captureItem.title = menuTitle(base: L10n.tr("menu.capture"), action: .capture, state: state)
        if state.isDelayedCaptureCountingDown {
            delayedCaptureItem.title = L10n.tr("menu.delayedCapture.cancel")
            delayedCaptureItem.submenu = nil
            delayedCaptureItem.action = #selector(cancelDelayedCaptureClicked)
            delayedCaptureItem.target = self
        } else {
            let base = L10n.format("menu.delayedCapture", state.delayedCaptureSeconds)
            delayedCaptureItem.title = menuTitle(base: base, action: .delayedCapture, state: state)
            delayedCaptureItem.action = #selector(delayedCaptureDefaultClicked)
            delayedCaptureItem.target = self
            delayedCaptureItem.submenu = makeDelayedCaptureSubmenu(defaultSeconds: state.delayedCaptureSeconds)
        }
        pinItem.title = menuTitle(base: L10n.tr("menu.pin"), action: .pin, state: state)
        whiteboardItem.title = menuTitle(
            base: L10n.tr("menu.whiteboard"),
            action: .openWhiteboard,
            state: state
        )
        let codeCardBase = state.hasClipboardTextForCodeCard
            ? L10n.tr("menu.codeCard.clipboard")
            : L10n.tr("menu.codeCard")
        codeCardItem.title = menuTitle(base: codeCardBase, action: .openCodeCard, state: state)
        captureOCRItem.title = menuTitle(
            base: L10n.tr("menu.captureOCR"),
            action: .captureOCR,
            state: state
        )
        let copyBase = L10n.tr("menu.recaptureCopy")
        let pinBase = L10n.tr("menu.recapturePin")
        recaptureCopyItem.title = menuTitle(base: copyBase, action: .captureLastRegionCopy, state: state)
        recapturePinItem.title = menuTitle(base: pinBase, action: .captureLastRegionPin, state: state)
        if !state.hasActiveSession, state.isOCRInProgress {
            cancelCaptureItem.title = L10n.tr("menu.cancelOCR")
            cancelCaptureItem.isEnabled = true
        } else {
            cancelCaptureItem.title = L10n.tr("menu.cancelCapture")
            cancelCaptureItem.isEnabled = state.hasActiveSession
        }
        recordScreenItem.title = menuTitle(
            base: L10n.tr("menu.recordScreen"),
            action: .recordScreen,
            state: state
        )
        stopRecordingItem.isHidden = !state.isRecordingActive
        stopRecordingItem.isEnabled = state.isRecordingActive
        recordCursorItem.title = L10n.tr("menu.recordCursor")
        recordCursorItem.state = state.recordingShowsCursor ? .on : .off
        recordCursorItem.isEnabled = !state.isRecordingActive
    }

    private func refreshPinMenuItems(state: StatusMenuState) {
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

    private func menuTitle(base: String, action: HotKeyAction, state: StatusMenuState) -> String {
        guard let shortcut = state.shortcuts[action] else { return base }
        return "\(base) (\(shortcut.displayString))"
    }

    func menuWillOpen(_: NSMenu) { refreshMenu() }
}

extension StatusBarController {
    private func refreshUpdateMenuItems(state: StatusMenuState) {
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
    }

    func setupMenu() {
        setupActionItems()
        menu.addItem(.separator())
        setupPreferenceItems()
        menu.addItem(.separator())
        setupUpdateItems()
        menu.addItem(.separator())
        setupPermissionAndQuitItems()
    }

    private func setupActionItems() {
        addMenuItem(captureItem, action: #selector(captureClicked))
        menu.addItem(delayedCaptureItem)
        addMenuItem(pinItem, action: #selector(pinClicked))
        addMenuItem(whiteboardItem, action: #selector(whiteboardClicked))
        addMenuItem(codeCardItem, action: #selector(codeCardClicked))
        addMenuItem(captureOCRItem, action: #selector(captureOCRClicked))
        addMenuItem(recaptureCopyItem, action: #selector(recaptureCopyClicked))
        addMenuItem(recapturePinItem, action: #selector(recapturePinClicked))
        addMenuItem(cancelCaptureItem, action: #selector(cancelCaptureClicked))
        addMenuItem(recordScreenItem, action: #selector(recordScreenClicked))
        addMenuItem(stopRecordingItem, action: #selector(stopRecordingClicked))
        addMenuItem(recordCursorItem, action: #selector(recordCursorClicked))
    }

    private func setupPreferenceItems() {
        addMenuItem(togglePinsVisibilityItem, action: #selector(togglePinsVisibilityClicked))
        addMenuItem(reopenClosedPinItem, action: #selector(reopenClosedPinClicked))
        addMenuItem(closeAllPinsItem, action: #selector(closeAllPinsClicked))
        addMenuItem(restoreMouseItem, action: #selector(restoreMouseClicked))
        menu.addItem(.separator())
        addMenuItem(magnifierItem, action: #selector(toggleMagnifierClicked))
        addMenuItem(snappingItem, action: #selector(toggleSnappingClicked))
        addMenuItem(copyAsFileItem, action: #selector(toggleCopyAsFileClicked))

        shortcutSettingsItem.action = #selector(shortcutSettingsClicked)
        shortcutSettingsItem.keyEquivalentModifierMask = [.command]
        shortcutSettingsItem.target = self
        menu.addItem(shortcutSettingsItem)
    }

    private func makeDelayedCaptureSubmenu(defaultSeconds: Int) -> NSMenu {
        let submenu = NSMenu()
        let defaultItem = NSMenuItem(
            title: L10n.format("menu.delayedCapture.default", defaultSeconds),
            action: #selector(delayedCaptureDefaultClicked),
            keyEquivalent: ""
        )
        defaultItem.target = self
        submenu.addItem(defaultItem)
        submenu.addItem(.separator())
        for seconds in [3, 5, 10] {
            let item = NSMenuItem(
                title: L10n.format("menu.delayedCapture.seconds", seconds),
                action: #selector(delayedCapturePresetClicked(_:)),
                keyEquivalent: ""
            )
            item.tag = seconds
            item.target = self
            submenu.addItem(item)
        }
        return submenu
    }

    private func setupUpdateItems() {
        updateAvailableItem.isHidden = true
        addMenuItem(updateAvailableItem, action: #selector(showAvailableUpdateClicked))
        currentVersionItem.isEnabled = false
        menu.addItem(currentVersionItem)
        addMenuItem(checkForUpdatesItem, action: #selector(checkForUpdatesClicked))
        addMenuItem(autoCheckUpdatesItem, action: #selector(toggleAutoCheckUpdatesClicked))
    }

    private func setupPermissionAndQuitItems() {
        permissionStatusItem.isEnabled = false
        menu.addItem(permissionStatusItem)

        openSettingsItem.action = #selector(openPermissionSettingsClicked)
        openSettingsItem.target = self
        menu.addItem(openSettingsItem)

        checkPermissionItem.action = #selector(checkPermissionClicked)
        checkPermissionItem.target = self
        menu.addItem(checkPermissionItem)
        menu.addItem(.separator())
        quitItem.action = #selector(quitClicked)
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addMenuItem(_ item: NSMenuItem, action: Selector) {
        item.action = action
        item.target = self
        menu.addItem(item)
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
    private func recordScreenClicked() { onRecordScreen?() }
    @objc
    private func stopRecordingClicked() { onStopRecording?() }
    @objc
    private func recordCursorClicked() { onToggleRecordCursor?() }
    @objc
    private func togglePinsVisibilityClicked() { onTogglePinsVisibility?() }
    @objc
    private func reopenClosedPinClicked() { onReopenClosedPin?() }
    @objc
    private func closeAllPinsClicked() { onCloseAllPins?() }
    @objc
    private func restoreMouseClicked() { onRestoreMouseEvents?() }
    @objc
    private func toggleMagnifierClicked() { onToggleMagnifier?() }
    @objc
    private func toggleSnappingClicked() { onToggleWindowSnapping?() }
    @objc
    private func toggleCopyAsFileClicked() { onToggleCopyAsFile?() }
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
