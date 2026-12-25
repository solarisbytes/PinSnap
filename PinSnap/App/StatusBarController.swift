import AppKit

struct StatusMenuState {
    var shortcuts: [HotKeyAction: HotKeyShortcut]
    var permissionGranted: Bool
    var hasActiveSession: Bool
    var mouseTransparentCount: Int = 0
    var magnifierEnabled: Bool = true
    var windowSnappingEnabled: Bool = false
    var copyAsFileEnabled: Bool = false
    var autoCheckUpdatesEnabled: Bool = true
    var isCheckingUpdate: Bool = false
    var isUpdateInstalling: Bool = false
    var currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    var availableUpdateVersion: String?
}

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
    private let pinItem = NSMenuItem()
    private let captureOCRItem = NSMenuItem()
    private let recaptureCopyItem = NSMenuItem()
    private let recapturePinItem = NSMenuItem()
    private let cancelCaptureItem = NSMenuItem(title: "取消当前截图", action: nil, keyEquivalent: "")
    private let restoreMouseItem = NSMenuItem(title: "取消所有鼠标穿透", action: nil, keyEquivalent: "")
    private let magnifierItem = NSMenuItem(title: "取色放大镜", action: nil, keyEquivalent: "")
    private let snappingItem = NSMenuItem(title: "窗口自动吸附", action: nil, keyEquivalent: "")
    private let copyAsFileItem = NSMenuItem(title: "复制截图为文件对象", action: nil, keyEquivalent: "")
    private let updateAvailableItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let currentVersionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let checkForUpdatesItem = NSMenuItem(title: "检查更新…", action: nil, keyEquivalent: "")
    private let autoCheckUpdatesItem = NSMenuItem(title: "自动检查更新", action: nil, keyEquivalent: "")
    private let permissionStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    var onCapture: (() -> Void)?
    var onPin: (() -> Void)?
    var onCaptureOCR: (() -> Void)?
    var onRecaptureCopy: (() -> Void)?
    var onRecapturePin: (() -> Void)?
    var onCancelCapture: (() -> Void)?
    var onRestoreMouseEvents: (() -> Void)?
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
        captureItem.title = menuTitle(base: "截图", action: .capture, shortcuts: state.shortcuts)
        pinItem.title = menuTitle(base: "贴图", action: .pin, shortcuts: state.shortcuts)
        captureOCRItem.title = menuTitle(base: "截图并识别文字", action: .captureOCR, shortcuts: state.shortcuts)
        recaptureCopyItem.title = menuTitle(
            base: "刷新上次选区并复制",
            action: .captureLastRegionCopy,
            shortcuts: state.shortcuts
        )
        recapturePinItem.title = menuTitle(
            base: "刷新上次选区并贴图",
            action: .captureLastRegionPin,
            shortcuts: state.shortcuts
        )
        cancelCaptureItem.isEnabled = state.hasActiveSession
        if state.mouseTransparentCount > 0 {
            restoreMouseItem.title = "取消所有鼠标穿透 (\(state.mouseTransparentCount))"
        } else {
            restoreMouseItem.title = "取消所有鼠标穿透"
        }
        magnifierItem.state = state.magnifierEnabled ? .on : .off
        snappingItem.state = state.windowSnappingEnabled ? .on : .off
        copyAsFileItem.state = state.copyAsFileEnabled ? .on : .off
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
        permissionStatusItem.title = state.permissionGranted ? "屏幕录制权限：已授权" : "屏幕录制权限：未授权"
    }

    private func menuTitle(
        base: String,
        action: HotKeyAction,
        shortcuts: [HotKeyAction: HotKeyShortcut]
    ) -> String {
        guard let shortcut = shortcuts[action] else { return base }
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

    func menuWillOpen(_: NSMenu) {
        refreshMenu()
    }

    private func refreshUpdateMenuItems(state: StatusMenuState) {
        autoCheckUpdatesItem.state = state.autoCheckUpdatesEnabled ? .on : .off
        autoCheckUpdatesItem.isEnabled = !state.isUpdateInstalling
        checkForUpdatesItem.title = state.isCheckingUpdate ? "正在检查更新…" : "检查更新…"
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

    private func setupMenu() {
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
        addMenuItem(pinItem, action: #selector(pinClicked))
        addMenuItem(captureOCRItem, action: #selector(captureOCRClicked))
        addMenuItem(recaptureCopyItem, action: #selector(recaptureCopyClicked))
        addMenuItem(recapturePinItem, action: #selector(recapturePinClicked))
        addMenuItem(cancelCaptureItem, action: #selector(cancelCaptureClicked))
    }

    private func setupPreferenceItems() {
        addMenuItem(restoreMouseItem, action: #selector(restoreMouseClicked))
        addMenuItem(magnifierItem, action: #selector(toggleMagnifierClicked))
        addMenuItem(snappingItem, action: #selector(toggleSnappingClicked))
        addMenuItem(copyAsFileItem, action: #selector(toggleCopyAsFileClicked))

        let shortcutSettingsItem = NSMenuItem(
            title: "快捷键设置…",
            action: #selector(shortcutSettingsClicked),
            keyEquivalent: ""
        )
        shortcutSettingsItem.target = self
        menu.addItem(shortcutSettingsItem)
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

        let openSettingsItem = NSMenuItem(
            title: "打开系统设置（屏幕录制）",
            action: #selector(openPermissionSettingsClicked),
            keyEquivalent: ""
        )
        openSettingsItem.target = self
        menu.addItem(openSettingsItem)

        let checkPermissionItem = NSMenuItem(
            title: "重新检查权限",
            action: #selector(checkPermissionClicked),
            keyEquivalent: ""
        )
        checkPermissionItem.target = self
        menu.addItem(checkPermissionItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 PinSnap", action: #selector(quitClicked), keyEquivalent: "q")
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
    private func pinClicked() { onPin?() }
    @objc
    private func captureOCRClicked() { onCaptureOCR?() }
    @objc
    private func recaptureCopyClicked() { onRecaptureCopy?() }
    @objc
    private func recapturePinClicked() { onRecapturePin?() }
    @objc
    private func cancelCaptureClicked() { onCancelCapture?() }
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

@MainActor
private final class StatusToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class StatusToastView: NSView {
    var message: String = "" {
        didSet { needsDisplay = true }
    }

    private let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor.white
    ]

    override var fittingSize: CGSize {
        let size = (message as NSString).size(withAttributes: attributes)
        return CGSize(width: ceil(size.width) + 32, height: ceil(size.height) + 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSColor(white: 0.1, alpha: 0.88).setFill()
        path.fill()
        NSColor(white: 1.0, alpha: 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()

        let text = message as NSString
        let size = text.size(withAttributes: attributes)
        let origin = CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        text.draw(at: origin, withAttributes: attributes)
    }
}

@MainActor
private final class StatusToastController {
    private let panel: StatusToastPanel
    private let toastView = StatusToastView()
    private var generation: UInt64 = 0

    var windowNumber: Int? {
        panel.windowNumber > 0 ? panel.windowNumber : nil
    }

    init() {
        panel = StatusToastPanel(
            contentRect: CGRect(origin: .zero, size: CGSize(width: 120, height: 36)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = toastView
    }

    func show(_ message: String, duration: TimeInterval = 1.8) {
        guard let screen = currentScreen() else { return }
        toastView.message = message
        let size = toastView.fittingSize
        let visibleFrame = screen.visibleFrame
        let origin = CGPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.maxY - size.height - 28
        )
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        toastView.frame = CGRect(origin: .zero, size: size)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        generation &+= 1
        let currentGeneration = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, generation == currentGeneration else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == currentGeneration else { return }
                    self.panel.orderOut(nil)
                }
            }
        }
    }

    private func currentScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
