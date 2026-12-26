import AppKit
import OSLog

@MainActor
final class CodeCardWindowController: NSWindowController, NSWindowDelegate {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "CodeCard"
    )

    private let preferencesStore: CodeCardPreferencesStore
    let canvasView = CodeCardCanvasView()
    let dockView = CodeCardDockView()
    private let statusLabel = NSTextField(labelWithString: "")

    private var cardDocument: CodeCardDocument
    private var cachedRender: (document: CodeCardDocument, result: CodeCardRenderResult)?
    private var debounceTask: Task<Void, Never>?
    private var activeRenderTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var renderGeneration: UInt64 = 0
    private var activeRenderID: UInt64 = 0
    private var isRenderRunning = false
    private var hasPendingRender = false

    private(set) var hasUserEdits = false
    var lastLoadedClipboardChangeCount: Int?

    var onCopyImage: ((CGImage, CGSize) -> Void)?
    var onSaveImage: ((CGImage) -> Void)?
    var onQuickSaveImage: ((CGImage) -> Void)?
    var onPinImage: ((CGImage, CGSize, Bool, Bool) -> Void)?
    var onDropFileURLs: (([URL]) -> Void)?
    var onClose: (() -> Void)?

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
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("codeCard.window.title")
        window.minSize = NSSize(width: 820, height: 460)
        window.autorecalculatesKeyViewLoop = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        bindWindowShortcuts(window)
        buildContent(in: window)
        let lastNonTransparent = preferencesStore.loadLastNonTransparentBackgroundStyle()
        dockView.lastNonTransparentBackgroundStyle = lastNonTransparent
        if case let .gradient(preset) = lastNonTransparent {
            dockView.backgroundPopoverController.lastGradientPreset = preset
        }
        bindCallbacks()
        syncAllViews()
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
        syncAllViews()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        canvasView.focusEditor()
        scheduleRender(debounceMilliseconds: 0)
    }

    func windowWillClose(_: Notification) {
        debounceTask?.cancel()
        debounceTask = nil
        activeRenderID &+= 1
        activeRenderTask?.cancel()
        activeRenderTask = nil
        exportTask?.cancel()
        exportTask = nil
        isRenderRunning = false
        hasPendingRender = false
        canvasView.resetResizeHandles()
        dockView.cleanup()
        onClose?()
    }

    private func bindWindowShortcuts(_ window: CodeCardWindow) {
        window.onCopyShortcut = { [weak self] in self?.copyImageClicked() }
        window.onSaveShortcut = { [weak self] in self?.saveImageClicked() }
        window.onQuickSaveShortcut = { [weak self] in self?.quickSaveImageClicked() }
        window.onPinShortcut = { [weak self] in self?.pinImageClicked() }
    }

    private func buildContent(in window: NSWindow) {
        guard let contentView = window.contentView else { return }
        contentView.wantsLayer = true

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        dockView.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        statusLabel.textColor = .tertiaryLabelColor
        statusLabel.alignment = .right
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(canvasView)
        contentView.addSubview(statusLabel)
        contentView.addSubview(dockView)
        NSLayoutConstraint.activate([
            canvasView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            canvasView.topAnchor.constraint(equalTo: contentView.topAnchor),
            canvasView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            statusLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            dockView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            dockView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    private func syncAllViews() {
        canvasView.applyDocument(cardDocument)
        syncDockState()
    }

    private func syncDockState() {
        dockView.apply(
            style: cardDocument.style,
            language: cardDocument.language,
            resolvedLanguage: cardDocument.resolvedLanguage,
            annotations: cardDocument.annotations
        )
    }

    private func formatScale(_ scale: CGFloat) -> String {
        if abs(scale - scale.rounded()) < 0.01 {
            return "\(Int(scale.rounded()))x"
        }
        return String(format: "%.2fx", scale)
    }
}

extension CodeCardWindowController {
    private func bindCallbacks() {
        canvasView.onDocumentChanged = { [weak self] updated, isCodeEdit in
            guard let self else { return }
            cardDocument = updated
            hasUserEdits = true
            syncDockState()
            scheduleRender(debounceMilliseconds: isCodeEdit ? 40 : 0)
        }
        canvasView.onStyleCommitted = { [weak self] updatedStyle in
            guard let self else { return }
            cardDocument.style = updatedStyle
            preferencesStore.save(updatedStyle)
            syncDockState()
            scheduleRender(debounceMilliseconds: 0)
        }
        canvasView.onDiffBannerVisibilityChanged = { [weak self] isBannerVisible in
            self?.statusLabel.isHidden = isBannerVisible
        }
        canvasView.onDropFileURLs = { [weak self] urls in
            self?.onDropFileURLs?(urls)
        }
        dockView.onStyleChanged = { [weak self] updatedStyle in
            guard let self else { return }
            cardDocument.style = updatedStyle
            preferencesStore.save(updatedStyle)
            canvasView.updateStyle(updatedStyle)
            scheduleRender(debounceMilliseconds: 0)
        }
        dockView.onLanguageChanged = { [weak self] language in
            guard let self else { return }
            let changed = cardDocument.language != language
            cardDocument.language = language
            if changed {
                cardDocument.style.lastManualLanguage = language
                preferencesStore.save(cardDocument.style)
            }
            canvasView.updateLanguage(language)
            syncDockState()
            scheduleRender(debounceMilliseconds: 0)
        }
        dockView.onAnnotationAction = { [weak self] action in
            self?.canvasView.applyAnnotationAction(action)
        }
        dockView.onCopyImage = { [weak self] in self?.copyImageClicked() }
        dockView.onPinImage = { [weak self] in self?.pinImageClicked() }
        dockView.onSaveImage = { [weak self] in self?.saveImageClicked() }
        dockView.onQuickSaveImage = { [weak self] in self?.quickSaveImageClicked() }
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
        activeRenderID &+= 1
        let myRenderID = activeRenderID
        let generation = renderGeneration
        let snapshot = cardDocument
        let startedAt = CFAbsoluteTimeGetCurrent()
        activeRenderTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                CodeCardRenderer.render(document: snapshot)
            }.value
            guard let self, activeRenderID == myRenderID else { return }
            isRenderRunning = false
            activeRenderTask = nil
            if !Task.isCancelled, let result {
                cachedRender = (snapshot, result)
                if renderGeneration == generation {
                    let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
                    let langName = snapshot.resolvedLanguage.rawValue
                    let lineCount = result.metrics.visualLines.count
                    let message = "Code card render complete: lang=\(langName) " +
                        "lines=\(lineCount) elapsedMs=\(elapsedMs)"
                    logger.debug("\(message, privacy: .public)")
                    updateMetaLabels(result: result)
                }
            }
            if hasPendingRender {
                hasPendingRender = false
                requestBackgroundRender()
            }
        }
    }

    private func updateMetaLabels(result: CodeCardRenderResult) {
        let scaleText = formatScale(result.metrics.effectiveExportScale)
        var meta = "\(result.image.width) × \(result.image.height) px · \(scaleText)"
        if result.metrics.wasLineCountTruncated {
            let notice = L10n.format(
                "codeCard.preview.truncated",
                result.metrics.renderedSourceLineCount,
                result.metrics.totalSourceLines
            )
            meta += notice
            statusLabel.textColor = .systemOrange
        } else {
            statusLabel.textColor = .tertiaryLabelColor
        }
        statusLabel.stringValue = meta
        dockView.updateMetaText(meta)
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

    private func copyImageClicked() {
        exportRendered { [weak self] result in self?.onCopyImage?(result.image, result.pointSize) }
    }

    private func saveImageClicked() {
        exportRendered { [weak self] result in self?.onSaveImage?(result.image) }
    }

    private func quickSaveImageClicked() {
        exportRendered { [weak self] result in self?.onQuickSaveImage?(result.image) }
    }

    private func pinImageClicked() {
        exportRendered { [weak self] result in
            self?.onPinImage?(
                result.image,
                result.pointSize,
                result.metrics.hasBakedShadow,
                result.metrics.hasBakedCornerRadius
            )
        }
    }
}
