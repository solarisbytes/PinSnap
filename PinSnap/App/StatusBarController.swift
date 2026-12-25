import AppKit

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    // 强引用持有 status item，避免图标被释放。
    let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let toastController = StatusToastController()
    private var tooltipResetWorkItem: DispatchWorkItem?
    let baseStatusIcon: NSImage?
    private var baseToolTip = "PinSnap 截图贴图"
    var lastHasUpdateBadge: Bool?
    var lastBadgeIsDark: Bool?
    var lastAvailableUpdateVersion: String?
    private var appearanceObservation: NSKeyValueObservation?

    private let captureItem = NSMenuItem()
    private let delayedCaptureItem = NSMenuItem()
    private let pinItem = NSMenuItem()
    private let whiteboardItem = NSMenuItem()
    private let codeCardItem = NSMenuItem()
    private let captureOCRItem = NSMenuItem()
    private let recaptureCopyItem = NSMenuItem()
    private let recapturePinItem = NSMenuItem()
    private let cancelCaptureItem = NSMenuItem(title: "取消当前截图", action: nil, keyEquivalent: "")
    private let togglePinsVisibilityItem = NSMenuItem()
    private let reopenClosedPinItem = NSMenuItem()
    private let closeAllPinsItem = NSMenuItem(title: "关闭全部贴图", action: nil, keyEquivalent: "")
    private let restoreMouseItem = NSMenuItem(title: "取消所有鼠标穿透", action: nil, keyEquivalent: "")
    private let magnifierItem = NSMenuItem(title: "取色放大镜", action: nil, keyEquivalent: "")
    private let snappingItem = NSMenuItem(title: "窗口自动吸附", action: nil, keyEquivalent: "")
    private let copyAsFileItem = NSMenuItem(title: "复制截图为文件对象", action: nil, keyEquivalent: "")
    private let updateAvailableItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let currentVersionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let checkForUpdatesItem = NSMenuItem(title: "检查更新…", action: nil, keyEquivalent: "")
    private let autoCheckUpdatesItem = NSMenuItem(title: "自动检查更新", action: nil, keyEquivalent: "")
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

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let templateIcon = NSImage(named: NSImage.Name("MenuBarIcon"))
        templateIcon?.isTemplate = true
        baseStatusIcon = templateIcon
        super.init()

        if let button = statusItem.button {
            button.image = baseStatusIcon
            button.image?.accessibilityDescription = "PinSnap"
            button.toolTip = baseToolTip
            let dropView = StatusBarDropTargetView(frame: button.bounds)
            dropView.autoresizingMask = [.width, .height]
            dropView.onDropFileURLs = { [weak self] urls in
                self?.onDropExternalImageFiles?(urls)
            }
            button.addSubview(dropView)
            appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, let availableVersion = lastAvailableUpdateVersion else { return }
                    updateStatusButtonAppearance(availableUpdateVersion: availableVersion, forceRedraw: true)
                }
            }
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
        baseToolTip = Self.statusToolTip(
            currentVersion: state.currentVersion,
            availableUpdateVersion: state.availableUpdateVersion
        )
        lastAvailableUpdateVersion = state.availableUpdateVersion
        updateStatusButtonAppearance(availableUpdateVersion: state.availableUpdateVersion)
        if tooltipResetWorkItem == nil {
            statusItem.button?.toolTip = baseToolTip
        }
        permissionStatusItem.title = state.permissionGranted
            ? L10n.tr("menu.permission.granted", fallback: "屏幕录制权限：已授权")
            : L10n.tr("menu.permission.denied", fallback: "屏幕录制权限：未授权")
    }

    private func refreshLocalizedPreferenceTitles() {
        magnifierItem.title = L10n.tr("menu.magnifier", fallback: "取色放大镜")
        snappingItem.title = L10n.tr("menu.snapping", fallback: "窗口自动吸附")
        copyAsFileItem.title = L10n.tr("menu.copyAsFile", fallback: "复制截图为文件对象")
        shortcutSettingsItem.title = L10n.tr("menu.preferences", fallback: "偏好设置…")
        autoCheckUpdatesItem.title = L10n.tr("menu.autoCheckUpdates", fallback: "自动检查更新")
        openSettingsItem.title = L10n.tr("menu.permission.openSettings", fallback: "打开系统设置（屏幕录制）")
        checkPermissionItem.title = L10n.tr("menu.permission.recheck", fallback: "重新检查权限")
        quitItem.title = L10n.tr("menu.quit", fallback: "退出 PinSnap")
    }

    private func refreshCaptureMenuItems(state: StatusMenuState) {
        captureItem.title = menuTitle(base: L10n.tr("menu.capture", fallback: "截图"), action: .capture, state: state)
        if state.isDelayedCaptureCountingDown {
            delayedCaptureItem.title = L10n.tr("menu.delayedCapture.cancel", fallback: "取消延时截图")
            delayedCaptureItem.submenu = nil
            delayedCaptureItem.action = #selector(cancelDelayedCaptureClicked)
            delayedCaptureItem.target = self
        } else {
            let base = L10n.format("menu.delayedCapture", fallback: "延时截图 (%d 秒)", state.delayedCaptureSeconds)
            delayedCaptureItem.title = menuTitle(base: base, action: .delayedCapture, state: state)
            delayedCaptureItem.action = #selector(delayedCaptureDefaultClicked)
            delayedCaptureItem.target = self
            delayedCaptureItem.submenu = makeDelayedCaptureSubmenu(defaultSeconds: state.delayedCaptureSeconds)
        }
        pinItem.title = menuTitle(base: L10n.tr("menu.pin", fallback: "贴图"), action: .pin, state: state)
        whiteboardItem.title = menuTitle(
            base: L10n.tr("menu.whiteboard", fallback: "新建白板贴图"),
            action: .openWhiteboard,
            state: state
        )
        let codeCardBase = state.hasClipboardTextForCodeCard
            ? L10n.tr("menu.codeCard.clipboard", fallback: "新建代码卡片（从剪贴板）")
            : L10n.tr("menu.codeCard", fallback: "新建代码卡片")
        codeCardItem.title = menuTitle(base: codeCardBase, action: .openCodeCard, state: state)
        captureOCRItem.title = menuTitle(
            base: L10n.tr("menu.captureOCR", fallback: "截图并识别文字"),
            action: .captureOCR,
            state: state
        )
        let copyBase = L10n.tr("menu.recaptureCopy", fallback: "刷新上次选区并复制")
        let pinBase = L10n.tr("menu.recapturePin", fallback: "刷新上次选区并贴图")
        recaptureCopyItem.title = menuTitle(base: copyBase, action: .captureLastRegionCopy, state: state)
        recapturePinItem.title = menuTitle(base: pinBase, action: .captureLastRegionPin, state: state)
        cancelCaptureItem.title = L10n.tr("menu.cancelCapture", fallback: "取消当前截图")
        cancelCaptureItem.isEnabled = state.hasActiveSession
    }

    private func refreshPinMenuItems(state: StatusMenuState) {
        let visibilityBase = state.arePinsHidden
            ? L10n.tr("menu.pins.showAll", fallback: "显示全部贴图")
            : L10n.tr("menu.pins.hideAll", fallback: "隐藏全部贴图")
        togglePinsVisibilityItem.title = menuTitle(base: visibilityBase, action: .togglePinsVisibility, state: state)
        togglePinsVisibilityItem.isEnabled = state.pinCount > 0
        let reopenBase = L10n.tr("menu.pins.reopen", fallback: "重新打开最近关闭的贴图")
        reopenClosedPinItem.title = menuTitle(base: reopenBase, action: .reopenLastClosedPin, state: state)
        reopenClosedPinItem.isEnabled = state.canReopenClosedPin
        closeAllPinsItem.title = state.pinCount > 0
            ? L10n.format("menu.pins.closeAll.count", fallback: "关闭全部贴图 (%d)", state.pinCount)
            : L10n.tr("menu.pins.closeAll", fallback: "关闭全部贴图")
        closeAllPinsItem.isEnabled = state.pinCount > 0
        let restoreBase = state.mouseTransparentCount > 0
            ? L10n.format("menu.pins.restoreMouse.count", fallback: "取消所有鼠标穿透 (%d)", state.mouseTransparentCount)
            : L10n.tr("menu.pins.restoreMouse", fallback: "取消所有鼠标穿透")
        restoreMouseItem.title = menuTitle(base: restoreBase, action: .restoreAllMouseEvents, state: state)
    }

    private func menuTitle(base: String, action: HotKeyAction, state: StatusMenuState) -> String {
        guard let shortcut = state.shortcuts[action] else { return base }
        return "\(base) (\(shortcut.displayString))"
    }

    func showTransientStatusTooltip(_ message: String) {
        if let button = statusItem.button {
            tooltipResetWorkItem?.cancel()
            button.toolTip = message
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                statusItem.button?.toolTip = baseToolTip
                tooltipResetWorkItem = nil
            }
            tooltipResetWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: workItem)
        }
        toastController.show(message)
    }

    func menuWillOpen(_: NSMenu) { refreshMenu() }
}

extension StatusBarController {
    private func refreshUpdateMenuItems(state: StatusMenuState) {
        autoCheckUpdatesItem.state = state.autoCheckUpdatesEnabled ? .on : .off
        autoCheckUpdatesItem.isEnabled = !state.isUpdateInstalling
        checkForUpdatesItem.title = state.isCheckingUpdate
            ? L10n.tr("menu.checkingUpdates", fallback: "正在检查更新…")
            : L10n.tr("menu.checkUpdates", fallback: "检查更新…")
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
            title: L10n.format("menu.delayedCapture.default", fallback: "默认（%d 秒）", defaultSeconds),
            action: #selector(delayedCaptureDefaultClicked),
            keyEquivalent: ""
        )
        defaultItem.target = self
        submenu.addItem(defaultItem)
        submenu.addItem(.separator())
        for seconds in [3, 5, 10] {
            let item = NSMenuItem(
                title: L10n.format("menu.delayedCapture.seconds", fallback: "%d 秒后截图", seconds),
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
        updateAvailableItem.image = Self.makeRedDotImage()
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
