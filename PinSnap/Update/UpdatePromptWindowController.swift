import AppKit
import OSLog

enum UpdatePromptPresentation {
    case updateAvailable(ValidatedReleaseUpdate)
    case upToDate(version: String)
    case requiresNewerSystem(version: String, minimumSystem: String)
    case failed(message: String)
}

/// 非模态更新提示窗口：仅用户主动触发时激活展示，不使用 NSAlert.runModal。
@MainActor
final class UpdatePromptWindowController: NSWindowController, NSWindowDelegate {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "Update"
    )

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let notesScrollView = NSTextView.scrollableTextView()
    private let actionButton = NSButton(title: "", target: nil, action: nil)
    private let releasePageButton = NSButton(title: "发布页", target: nil, action: nil)
    private let closeButton = NSButton(title: "稍后提醒", target: nil, action: nil)

    private var activeUpdate: ValidatedReleaseUpdate?
    private var currentReleaseNotesURL: URL?
    private var fallbackDownloadURL: URL?
    private var retryHandler: (() -> Void)?
    private var installRetryHandler: (() -> Void)?
    private let installHandler: ((ValidatedReleaseUpdate) -> Void)?
    private var isInstalling = false
    var onCancelInstall: ((Bool) -> Void)?

    init(installHandler: ((ValidatedReleaseUpdate) -> Void)? = nil) {
        self.installHandler = installHandler
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "软件更新"
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        super.init(window: window)
        window.delegate = self
        setupContent(in: window)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func present(_ presentation: UpdatePromptPresentation, retryHandler: (() -> Void)? = nil) {
        self.retryHandler = retryHandler
        activeUpdate = nil
        currentReleaseNotesURL = nil
        fallbackDownloadURL = nil
        installRetryHandler = nil
        isInstalling = false
        actionButton.isHidden = false
        actionButton.isEnabled = true
        releasePageButton.isHidden = true
        releasePageButton.title = "发布页"
        closeButton.isEnabled = true
        notesScrollView.isHidden = true
        closeButton.title = "关闭"

        switch presentation {
        case let .updateAvailable(update):
            titleLabel.stringValue = "发现新版本 v\(update.displayVersion)"
            detailLabel.stringValue = "自动校验 SHA256 与签名后替换重启（当前 " + currentVersionText()
                + "）。更新后可能需重新授权屏幕录制。"
            actionButton.title = "下载并自动安装"
            releasePageButton.isHidden = false
            closeButton.title = "稍后提醒"
            activeUpdate = update
            currentReleaseNotesURL = update.releaseNotesURL
            if !update.notes.isEmpty {
                notesScrollView.isHidden = false
                (notesScrollView.documentView as? NSTextView)?.string = update.notes
            }
        case let .upToDate(version):
            titleLabel.stringValue = "已是最新版本"
            detailLabel.stringValue = "当前版本 \(version) 已是最新发布版本。"
            actionButton.isHidden = true
            closeButton.title = "好"
        case let .requiresNewerSystem(version, minimumSystem):
            titleLabel.stringValue = "需要更高 macOS 版本"
            detailLabel.stringValue = "新版本 v\(version) 需要 macOS \(minimumSystem) 或更高版本，当前系统暂不适合安装。"
            actionButton.isHidden = true
            closeButton.title = "好"
        case let .failed(message):
            titleLabel.stringValue = "检查更新失败"
            detailLabel.stringValue = message
            actionButton.title = "重试"
            actionButton.isEnabled = retryHandler != nil
        }

        showWindowAndActivate()
    }

    func presentInstalling(update: ValidatedReleaseUpdate, status: String, canCancel: Bool = true) {
        isInstalling = canCancel
        installRetryHandler = nil
        fallbackDownloadURL = nil
        titleLabel.stringValue = "正在更新到 v\(update.displayVersion)"
        detailLabel.stringValue = status
        actionButton.isHidden = true
        releasePageButton.isHidden = true
        closeButton.title = canCancel ? "取消" : "请稍候"
        closeButton.isEnabled = canCancel
    }

    func presentRestarting(version: String) {
        isInstalling = false
        titleLabel.stringValue = "正在完成更新"
        detailLabel.stringValue = "新版本 v\(version) 已安装，正在启动新版本并退出当前应用…"
        actionButton.isHidden = true
        releasePageButton.isHidden = true
        closeButton.title = "请稍候"
        closeButton.isEnabled = false
    }

    func presentInstallFailure(
        message: String,
        update: ValidatedReleaseUpdate,
        retryHandler: @escaping () -> Void
    ) {
        isInstalling = false
        activeUpdate = update
        installRetryHandler = retryHandler
        currentReleaseNotesURL = update.releaseNotesURL
        fallbackDownloadURL = update.downloadURL
        titleLabel.stringValue = "自动安装未完成"
        detailLabel.stringValue = message + "\n也可以改用浏览器下载 zip 手动安装。"
        actionButton.title = "重试自动安装"
        actionButton.isEnabled = true
        actionButton.isHidden = false
        releasePageButton.title = "浏览器下载"
        releasePageButton.isHidden = false
        closeButton.title = "关闭"
        closeButton.isEnabled = true
        showWindowAndActivate()
    }

    private func showWindowAndActivate() {
        guard let window else { return }
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_: Notification) {
        if isInstalling {
            isInstalling = false
            onCancelInstall?(false)
        }
    }

    private func currentVersionText() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "未知"
    }

    private func setupContent(in window: NSWindow) {
        guard let contentView = window.contentView else { return }

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.frame = NSRect(x: 24, y: 248, width: 432, height: 24)
        contentView.addSubview(titleLabel)

        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.frame = NSRect(x: 24, y: 188, width: 432, height: 60)
        contentView.addSubview(detailLabel)

        notesScrollView.frame = NSRect(x: 24, y: 62, width: 432, height: 122)
        if let textView = notesScrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.font = .systemFont(ofSize: 11)
        }
        contentView.addSubview(notesScrollView)

        configureButton(actionButton, action: #selector(actionClicked))
        configureButton(releasePageButton, action: #selector(releasePageClicked))
        configureButton(closeButton, action: #selector(closeClicked))
        actionButton.bezelColor = .controlAccentColor

        releasePageButton.frame = NSRect(x: 136, y: 18, width: 100, height: 30)
        actionButton.frame = NSRect(x: 244, y: 18, width: 116, height: 30)
        closeButton.frame = NSRect(x: 368, y: 18, width: 88, height: 30)
        contentView.addSubview(releasePageButton)
        contentView.addSubview(actionButton)
        contentView.addSubview(closeButton)
    }

    private func configureButton(_ button: NSButton, action: Selector) {
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 12)
    }

    @objc
    private func actionClicked() {
        guard !isInstalling else { return }
        if let installRetryHandler {
            self.installRetryHandler = nil
            installRetryHandler()
            return
        }
        if activeUpdate == nil, let retryHandler {
            window?.close()
            retryHandler()
            return
        }
        guard let activeUpdate else { return }
        if let installHandler {
            installHandler(activeUpdate)
        } else {
            openInBrowser(activeUpdate.downloadURL)
        }
    }

    @objc
    private func releasePageClicked() {
        if let fallbackDownloadURL {
            openInBrowser(fallbackDownloadURL)
        } else if let currentReleaseNotesURL {
            openInBrowser(currentReleaseNotesURL)
        }
    }

    @objc
    private func closeClicked() {
        if isInstalling {
            isInstalling = false
            if let onCancelInstall {
                onCancelInstall(true)
            } else {
                window?.close()
            }
        } else {
            window?.close()
        }
    }

    private func openInBrowser(_ url: URL) {
        if !NSWorkspace.shared.open(url) {
            logger.error("无法打开更新链接")
            detailLabel.stringValue = "无法自动打开浏览器，请手动前往 GitHub Releases 页面下载更新。"
        }
    }
}
