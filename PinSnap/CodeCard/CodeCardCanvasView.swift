import AppKit

@MainActor
final class CodeCardCanvasView: NSView, NSTextViewDelegate, NSTextFieldDelegate {
    let scrollView = NSScrollView()
    let stageView = CodeCardStageView()
    let backgroundFrame = CodeCardBackgroundFrameView()
    let leftResizeHandle = CodeCardResizeHandleView(side: .left)
    let rightResizeHandle = CodeCardResizeHandleView(side: .right)
    let shellView = CodeCardShellView()
    let trafficLightsView = CodeCardTrafficLightsView()
    let titleField = NSTextField()
    let gutterView: CodeCardInlineGutterView
    let textView = CodeEditorTextView()
    let diffBanner = NSStackView()

    var currentDocument = CodeCardDocument()
    var lastKnownCode = ""
    var lastKnownTitle = ""
    var dismissedDiffBanner = false
    var isUpdatingProgrammatically = false
    var isUpdatingGeometry = false
    var lastLaidOutBoundsSize: NSSize = .zero
    var pendingVisualUpdateTask: Task<Void, Never>?
    var menuTargetLines: Set<Int> = []

    var onDocumentChanged: ((CodeCardDocument, _ isCodeEdit: Bool) -> Void)?
    var onStyleCommitted: ((CodeCardStyle) -> Void)?
    var onDiffBannerVisibilityChanged: ((Bool) -> Void)?
    var onDropFileURLs: (([URL]) -> Void)? {
        didSet { textView.onDropFileURLs = onDropFileURLs }
    }

    // Test observability hooks
    var editorTextView: CodeEditorTextView { textView }
    var diffBannerView: NSView { diffBanner }
    var annotations: CodeLineAnnotations { currentDocument.annotations }
    var selectedLanguage: CodeLanguage { currentDocument.language }

    override init(frame frameRect: NSRect) {
        gutterView = CodeCardInlineGutterView(textView: textView)
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        buildUI()
        registerObservers()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    deinit {
        pendingVisualUpdateTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDiffBannerAppearance()
    }

    override func layout() {
        super.layout()
        guard abs(bounds.size.width - lastLaidOutBoundsSize.width) > 0.5
            || abs(bounds.size.height - lastLaidOutBoundsSize.height) > 0.5 else { return }
        lastLaidOutBoundsSize = bounds.size
        updateCanvasGeometry()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        CodeEditorTextView.droppedFileURLs(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = CodeEditorTextView.droppedFileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropFileURLs?(urls)
        return true
    }

    func focusEditor() {
        window?.makeFirstResponder(textView)
    }

    func applyDocument(_ document: CodeCardDocument) {
        pendingVisualUpdateTask?.cancel()
        pendingVisualUpdateTask = nil
        isUpdatingProgrammatically = true
        defer { isUpdatingProgrammatically = false }

        let codeReplaced = textView.string != document.code
        currentDocument = document
        if codeReplaced {
            textView.breakUndoCoalescing()
            textView.undoManager?.removeAllActions()
            textView.unmarkText()
            textView.string = document.code
            textView.lastTypographySignature = nil
            dismissedDiffBanner = false
        }
        lastKnownCode = document.code
        lastKnownTitle = document.title
        titleField.stringValue = document.title
        applyVisualStyling(forceTypography: codeReplaced)
        updateDiffBannerVisibility()
        updateCanvasGeometry()
    }

    func updateStyle(_ style: CodeCardStyle) {
        isUpdatingProgrammatically = true
        defer { isUpdatingProgrammatically = false }
        currentDocument.style = style
        applyVisualStyling()
        updateCanvasGeometry()
    }

    func updateLanguage(_ language: CodeLanguage) {
        currentDocument.language = language
        applyVisualStyling()
    }

    func selectedLineIndices() -> Set<Int> {
        CodeLineRangeHelper.selectedLineIndices(for: textView.selectedRange(), in: textView.string as NSString)
    }

    func applyAnnotationAction(_ action: CodeGutterAction, lines: Set<Int>? = nil) {
        let targetLines = lines ?? selectedLineIndices()
        switch action {
        case .highlight: currentDocument.annotations.toggleHighlight(lines: targetLines)
        case .blur: currentDocument.annotations.toggleBlur(lines: targetLines)
        case .diffAdded: currentDocument.annotations.toggleDiff(.added, lines: targetLines)
        case .diffRemoved: currentDocument.annotations.toggleDiff(.removed, lines: targetLines)
        case .toggleDimOthers: currentDocument.annotations.dimUnfocusedLines.toggle()
        case .toggleHideDiffMarkers: currentDocument.annotations.hideDiffMarkers.toggle()
        case .clear: currentDocument.annotations.clear(lines: targetLines)
        case .clearAll: currentDocument.annotations.clearAll()
        }
        applyVisualStyling()
        updateDiffBannerVisibility()
        updateCanvasGeometry()
        emitChange(isCodeEdit: false)
    }

    func triggerClearMarks() { applyAnnotationAction(.clear) }
    func triggerClearAllMarks() { applyAnnotationAction(.clearAll) }
    func triggerApplyDetectedDiff() { applyDetectedDiffClicked() }
    func triggerDismissDiffBanner() { dismissDiffBannerClicked() }

    func controlTextDidChange(_: Notification) {
        guard !isUpdatingProgrammatically else { return }
        syncTitleIfChanged()
    }

    func control(_: NSControl, textView _: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            focusEditor()
            return true
        }
        return false
    }

    func textDidChange(_: Notification) {
        guard !isUpdatingProgrammatically else { return }
        syncCodeIfChanged()
    }

    private func buildUI() {
        wantsLayer = true
        configureScrollStage()
        configureCardShell()
        configureDiffBanner()

        addSubview(scrollView)
        addSubview(diffBanner)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            diffBanner.centerXAnchor.constraint(equalTo: centerXAnchor),
            diffBanner.topAnchor.constraint(equalTo: topAnchor, constant: 12)
        ])
    }

    private func configureScrollStage() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.contentInsets = NSEdgeInsets(top: 12, left: 0, bottom: 86, right: 0)
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.documentView = stageView

        stageView.addSubview(backgroundFrame)
        stageView.addSubview(leftResizeHandle)
        stageView.addSubview(rightResizeHandle)
        backgroundFrame.addSubview(shellView)

        for handle in [leftResizeHandle, rightResizeHandle] {
            handle.onDragBegan = { [weak self] in
                self?.backgroundFrame.cardRect.width ?? CodeCardLayout.minAutoCardWidth
            }
            handle.onResize = { [weak self] width, isFinal in
                self?.resizeCardWidth(to: width, commit: isFinal)
            }
            handle.onResetWidth = { [weak self] in
                self?.resetCustomCardWidth()
            }
        }
    }

    private func configureCardShell() {
        shellView.textView = textView
        shellView.wantsLayer = true
        shellView.layer?.cornerRadius = CodeCardStyle.defaultCornerRadius
        shellView.layer?.masksToBounds = true
        shellView.layer?.borderWidth = 1

        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.alignment = .center
        titleField.font = .systemFont(ofSize: 12, weight: .medium)
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.delegate = self
        titleField.nextKeyView = textView

        configureTextView()
        gutterView.onSelectLine = { [weak self] line in
            self?.textView.selectLines(from: line, to: line)
            self?.focusEditor()
        }
        gutterView.contextMenuProvider = { [weak self] lines in
            self?.buildAnnotationMenu(for: lines) ?? NSMenu()
        }

        shellView.addSubview(trafficLightsView)
        shellView.addSubview(titleField)
        shellView.addSubview(gutterView)
        shellView.addSubview(textView)
    }

    private func configureTextView() {
        textView.isRichText = false
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = self
        textView.contextMenuProvider = { [weak self] lines in
            self?.buildAnnotationMenu(for: lines) ?? NSMenu()
        }
    }

    private func configureDiffBanner() {
        let label = NSTextField(labelWithString: L10n.tr("codeCard.diff.detected"))
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .labelColor

        let applyButton = NSButton(
            title: L10n.tr("codeCard.diff.apply"),
            target: self,
            action: #selector(applyDetectedDiffClicked)
        )
        applyButton.bezelStyle = .rounded
        applyButton.controlSize = .small

        let dismissButton = NSButton(
            image: NSImage(
                systemSymbolName: "xmark",
                accessibilityDescription: L10n.tr("common.cancel")
            ) ?? NSImage(),
            target: self,
            action: #selector(dismissDiffBannerClicked)
        )
        dismissButton.isBordered = false
        dismissButton.controlSize = .small

        diffBanner.setViews([label, applyButton, dismissButton], in: .leading)
        diffBanner.orientation = .horizontal
        diffBanner.alignment = .centerY
        diffBanner.spacing = 8
        diffBanner.edgeInsets = NSEdgeInsets(top: 5, left: 12, bottom: 5, right: 8)
        diffBanner.translatesAutoresizingMaskIntoConstraints = false
        diffBanner.wantsLayer = true
        diffBanner.layer?.cornerRadius = 14
        diffBanner.layer?.borderWidth = 1
        updateDiffBannerAppearance()
        diffBanner.isHidden = true
    }

    private func updateDiffBannerAppearance() {
        diffBanner.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        diffBanner.layer?.borderColor = NSColor.separatorColor.cgColor
    }

    private func registerObservers() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleClipViewBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        if let storage = textView.textStorage {
            center.addObserver(
                self,
                selector: #selector(handleTextStorageEdited(_:)),
                name: NSTextStorage.didProcessEditingNotification,
                object: storage
            )
        }
        if let undoManager = textView.undoManager {
            center.addObserver(
                self,
                selector: #selector(handleUndoRedoNotification),
                name: .NSUndoManagerDidUndoChange,
                object: undoManager
            )
            center.addObserver(
                self,
                selector: #selector(handleUndoRedoNotification),
                name: .NSUndoManagerDidRedoChange,
                object: undoManager
            )
        }
    }
}
