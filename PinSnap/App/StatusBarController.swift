import AppKit

struct StatusMenuState {
    var captureShortcut: HotKeyShortcut
    var pinShortcut: HotKeyShortcut
    var permissionGranted: Bool
    var hasActiveSession: Bool
    var mouseTransparentCount: Int = 0
    var magnifierEnabled: Bool = true
    var windowSnappingEnabled: Bool = false
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    // 强引用持有 status item，避免图标被释放。
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let toastController = StatusToastController()
    private var tooltipResetWorkItem: DispatchWorkItem?

    private let captureItem = NSMenuItem()
    private let pinItem = NSMenuItem()
    private let cancelCaptureItem = NSMenuItem(title: "取消当前截图", action: nil, keyEquivalent: "")
    private let restoreMouseItem = NSMenuItem(title: "取消所有鼠标穿透", action: nil, keyEquivalent: "")
    private let magnifierItem = NSMenuItem(title: "取色放大镜", action: nil, keyEquivalent: "")
    private let snappingItem = NSMenuItem(title: "窗口自动吸附", action: nil, keyEquivalent: "")
    private let permissionStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    var onCapture: (() -> Void)?
    var onPin: (() -> Void)?
    var onCancelCapture: (() -> Void)?
    var onRestoreMouseEvents: (() -> Void)?
    var onToggleMagnifier: (() -> Void)?
    var onToggleWindowSnapping: (() -> Void)?
    var onOpenShortcutSettings: (() -> Void)?
    var onOpenPermissionSettings: (() -> Void)?
    var onCheckPermission: (() -> Void)?
    var onQuit: (() -> Void)?
    var stateProvider: (() -> StatusMenuState)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(named: NSImage.Name("MenuBarIcon"))
            button.image?.isTemplate = true
            button.image?.accessibilityDescription = "PinSnap"
            button.toolTip = "PinSnap 截图贴图"
        }

        menu.delegate = self
        setupMenu()
        statusItem.menu = menu
        refreshMenu()
    }

    func refreshMenu() {
        guard let state = stateProvider?() else { return }
        captureItem.title = "截图 (\(state.captureShortcut.displayString))"
        pinItem.title = "贴图 (\(state.pinShortcut.displayString))"
        cancelCaptureItem.isEnabled = state.hasActiveSession
        if state.mouseTransparentCount > 0 {
            restoreMouseItem.title = "取消所有鼠标穿透 (\(state.mouseTransparentCount))"
        } else {
            restoreMouseItem.title = "取消所有鼠标穿透"
        }
        magnifierItem.state = state.magnifierEnabled ? .on : .off
        snappingItem.state = state.windowSnappingEnabled ? .on : .off
        permissionStatusItem.title = state.permissionGranted ? "屏幕录制权限：已授权" : "屏幕录制权限：未授权"
    }

    func showTransientStatusTooltip(_ message: String) {
        if let button = statusItem.button {
            tooltipResetWorkItem?.cancel()
            button.toolTip = message
            let workItem = DispatchWorkItem { [weak self] in
                self?.statusItem.button?.toolTip = "PinSnap 截图贴图"
                self?.tooltipResetWorkItem = nil
            }
            tooltipResetWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: workItem)
        }
        toastController.show(message)
    }

    func menuWillOpen(_: NSMenu) {
        refreshMenu()
    }

    private func setupMenu() {
        captureItem.action = #selector(captureClicked)
        captureItem.target = self
        menu.addItem(captureItem)

        pinItem.action = #selector(pinClicked)
        pinItem.target = self
        menu.addItem(pinItem)

        cancelCaptureItem.action = #selector(cancelCaptureClicked)
        cancelCaptureItem.target = self
        menu.addItem(cancelCaptureItem)
        menu.addItem(.separator())

        restoreMouseItem.action = #selector(restoreMouseClicked)
        restoreMouseItem.target = self
        menu.addItem(restoreMouseItem)

        magnifierItem.action = #selector(toggleMagnifierClicked)
        magnifierItem.target = self
        menu.addItem(magnifierItem)

        snappingItem.action = #selector(toggleSnappingClicked)
        snappingItem.target = self
        menu.addItem(snappingItem)

        let shortcutSettingsItem = NSMenuItem(
            title: "快捷键设置…",
            action: #selector(shortcutSettingsClicked),
            keyEquivalent: ""
        )
        shortcutSettingsItem.target = self
        menu.addItem(shortcutSettingsItem)
        menu.addItem(.separator())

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

    @objc
    private func captureClicked() { onCapture?() }
    @objc
    private func pinClicked() { onPin?() }
    @objc
    private func cancelCaptureClicked() { onCancelCapture?() }
    @objc
    private func restoreMouseClicked() { onRestoreMouseEvents?() }
    @objc
    private func toggleMagnifierClicked() { onToggleMagnifier?() }
    @objc
    private func toggleSnappingClicked() { onToggleWindowSnapping?() }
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
