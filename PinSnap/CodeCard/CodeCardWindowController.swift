import AppKit
import OSLog

@MainActor
final class CodeCardWindowController: NSWindowController, NSWindowDelegate {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "CodeCard"
    )

    private let preferencesStore: CodeCardPreferencesStore
    let editorView = CodeCardEditorView()
    let styleControlsView = CodeCardStyleControlsView()
    let previewView = CodeCardPreviewView()
    private let splitView = NSSplitView()
    private let actionBar = NSStackView()

    private var cardDocument: CodeCardDocument
    private var cachedRender: (document: CodeCardDocument, result: CodeCardRenderResult)?
    private var debounceTask: Task<Void, Never>?
    private var activeRenderTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var renderGeneration: UInt64 = 0
    private var isRenderRunning = false
    private var hasPendingRender = false

    private(set) var hasUserEdits = false
    var lastLoadedClipboardChangeCount: Int?

    var onCopyImage: ((CGImage, CGSize) -> Void)?
    var onSaveImage: ((CGImage) -> Void)?
    var onQuickSaveImage: ((CGImage) -> Void)?
    var onPinImage: ((CGImage, CGSize, Bool) -> Void)?
    var onDropFileURLs: (([URL]) -> Void)?
    var onClose: (() -> Void)?

    var actionBarView: NSStackView { actionBar }

    init(preferencesStore: CodeCardPreferencesStore) {
        self.preferencesStore = preferencesStore
        let style = preferencesStore.load()
        cardDocument = CodeCardDocument(
            code: "",
            title: "",
            language: style.lastManualLanguage,
            style: style
        )

        let window = CodeCardWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("codeCard.window.title", fallback: "代码美化卡片")
        window.minSize = NSSize(width: 820, height: 520)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        bindWindowShortcuts(window)
        buildContent(in: window)
        bindCallbacks()
        editorView.applyDocument(cardDocument)
        styleControlsView.applyStyle(cardDocument.style)
        window.center()
        scheduleRender(debounceMilliseconds: 0)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func showWindowAndActivate(code: String? = nil, title: String? = nil, language: CodeLanguage? = nil) {
        var didReplaceContent = false
        if let code {
            cardDocument.code = code
            cardDocument.annotations.clearAll()
            didReplaceContent = true
        }
        if let title {
            cardDocument.title = title
            didReplaceContent = true
        }
        if let language {
            cardDocument.language = language
        }
        if didReplaceContent {
            hasUserEdits = false
        }
        editorView.applyDocument(cardDocument)
        styleControlsView.applyStyle(cardDocument.style)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        editorView.focusEditor()
        scheduleRender(debounceMilliseconds: 0)
    }

    func windowWillClose(_: Notification) {
        debounceTask?.cancel()
        debounceTask = nil
        activeRenderTask?.cancel()
        activeRenderTask = nil
        exportTask?.cancel()
        exportTask = nil
        isRenderRunning = false
        hasPendingRender = false
        styleControlsView.cleanup()
        onClose?()
    }

    private func bindWindowShortcuts(_ window: CodeCardWindow) {
        window.onCopyShortcut = { [weak self] in self?.copyImageClicked() }
        window.onSaveShortcut = { [weak self] in self?.saveImageClicked() }
        window.onQuickSaveShortcut = { [weak self] in self?.quickSaveImageClicked() }
        window.onPinShortcut = { [weak self] in self?.pinImageClicked() }
    }

    private func buildContent(in window: NSWindow) {
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false

        let rightPane = NSView()
        rightPane.translatesAutoresizingMaskIntoConstraints = false
        styleControlsView.translatesAutoresizingMaskIntoConstraints = false
        previewView.translatesAutoresizingMaskIntoConstraints = false
        configureActionBar()
        actionBar.translatesAutoresizingMaskIntoConstraints = false

        rightPane.addSubview(styleControlsView)
        rightPane.addSubview(previewView)
        rightPane.addSubview(actionBar)
        NSLayoutConstraint.activate([
            styleControlsView.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 10),
            styleControlsView.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -10),
            styleControlsView.topAnchor.constraint(equalTo: rightPane.topAnchor, constant: 8),
            previewView.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            previewView.topAnchor.constraint(equalTo: styleControlsView.bottomAnchor, constant: 6),
            previewView.bottomAnchor.constraint(equalTo: actionBar.topAnchor, constant: -6),
            actionBar.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 12),
            actionBar.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -12),
            actionBar.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor, constant: -10)
        ])

        splitView.addArrangedSubview(editorView)
        splitView.addArrangedSubview(rightPane)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        editorView.widthAnchor.constraint(greaterThanOrEqualToConstant: 330).isActive = true
        rightPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 470).isActive = true

        guard let contentView = window.contentView else { return }
        contentView.addSubview(splitView)
        NSLayoutConstraint.activate([
            splitView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: contentView.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        splitView.setPosition(380, ofDividerAt: 0)
    }

    private func configureActionBar() {
        let pinButton = makeActionButton(
            L10n.tr("codeCard.action.pin", fallback: "贴图 (⇧⌘P)"),
            #selector(pinImageClicked)
        )
        let quickSaveButton = makeActionButton(
            L10n.tr("codeCard.action.quickSave", fallback: "快捷保存 (⇧⌘S)"),
            #selector(quickSaveImageClicked)
        )
        let saveButton = makeActionButton(
            L10n.tr("codeCard.action.save", fallback: "保存… (⌘S)"),
            #selector(saveImageClicked)
        )
        let copyButton = makeActionButton(
            L10n.tr("codeCard.action.copy", fallback: "复制图像 (⌘↩)"),
            #selector(copyImageClicked)
        )
        actionBar.setViews([NSView(), pinButton, quickSaveButton, saveButton, copyButton], in: .leading)
        actionBar.orientation = .horizontal
        actionBar.spacing = 6
        actionBar.alignment = .centerY
    }

    private func makeActionButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }
}

extension CodeCardWindowController {
    private func bindCallbacks() {
        editorView.onDocumentChanged = { [weak self] code, title, language, annotations, isCodeEdit in
            guard let self else { return }
            let languageChanged = cardDocument.language != language
            cardDocument.code = code
            cardDocument.title = title
            cardDocument.language = language
            cardDocument.annotations = annotations
            hasUserEdits = true
            if languageChanged {
                cardDocument.style.lastManualLanguage = language
                preferencesStore.save(cardDocument.style)
            }
            editorView.updateResolvedLanguage(cardDocument.resolvedLanguage)
            scheduleRender(debounceMilliseconds: isCodeEdit ? 30 : 0)
        }
        editorView.onDropFileURLs = { [weak self] urls in
            self?.onDropFileURLs?(urls)
        }
        previewView.onDropFileURLs = { [weak self] urls in
            self?.onDropFileURLs?(urls)
        }
        styleControlsView.onStyleChanged = { [weak self] updatedStyle in
            guard let self else { return }
            cardDocument.style = updatedStyle
            preferencesStore.save(updatedStyle)
            scheduleRender(debounceMilliseconds: 0)
        }
    }

    private func scheduleRender(debounceMilliseconds: UInt64) {
        debounceTask?.cancel()
        renderGeneration &+= 1
        if debounceMilliseconds == 0 {
            requestBackgroundRender()
            return
        }
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: debounceMilliseconds * 1_000_000)
            guard !Task.isCancelled else { return }
            self?.requestBackgroundRender()
        }
    }

    private func requestBackgroundRender() {
        if isRenderRunning {
            hasPendingRender = true
            return
        }
        isRenderRunning = true
        let generation = renderGeneration
        let snapshot = cardDocument
        let startedAt = CFAbsoluteTimeGetCurrent()
        activeRenderTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                CodeCardRenderer.render(document: snapshot)
            }.value
            guard let self else { return }
            isRenderRunning = false
            activeRenderTask = nil
            if !Task.isCancelled, let result {
                cachedRender = (snapshot, result)
                if renderGeneration == generation {
                    let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
                    let langName = snapshot.resolvedLanguage.rawValue
                    let lineCount = result.metrics.visualLines.count
                    logger.debug(
                        "代码卡片渲染完成: lang=\(langName, privacy: .public) lines=\(lineCount) elapsedMs=\(elapsedMs)"
                    )
                    previewView.update(result: result, isTransparent: snapshot.style.backgroundStyle.isTransparent)
                }
            }
            if hasPendingRender {
                hasPendingRender = false
                requestBackgroundRender()
            }
        }
    }

    private func exportRendered(_ action: @escaping @MainActor (CodeCardRenderResult) -> Void) {
        let snapshot = cardDocument
        if let cached = cachedRender, cached.document == snapshot {
            action(cached.result)
            return
        }
        exportTask?.cancel()
        exportTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                CodeCardRenderer.render(document: snapshot)
            }.value
            guard !Task.isCancelled, let self, let result else { return }
            exportTask = nil
            if cardDocument == snapshot {
                cachedRender = (snapshot, result)
            }
            action(result)
        }
    }

    @objc
    private func copyImageClicked() {
        exportRendered { [weak self] result in self?.onCopyImage?(result.image, result.pointSize) }
    }

    @objc
    private func saveImageClicked() {
        exportRendered { [weak self] result in self?.onSaveImage?(result.image) }
    }

    @objc
    private func quickSaveImageClicked() {
        exportRendered { [weak self] result in self?.onQuickSaveImage?(result.image) }
    }

    @objc
    private func pinImageClicked() {
        exportRendered { [weak self] result in
            self?.onPinImage?(result.image, result.pointSize, result.metrics.hasBakedShadow)
        }
    }
}
