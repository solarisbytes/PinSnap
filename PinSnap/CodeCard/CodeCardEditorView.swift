import AppKit

@MainActor
final class CodeCardEditorView: NSView, NSTextViewDelegate, NSTextFieldDelegate {
    let titleField = NSTextField()
    let languagePopup = NSPopUpButton()
    let diffBanner = NSStackView()
    let hideDiffCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let scrollView = NSScrollView()
    let textView = CodeEditorTextView()
    var gutterView: CodeLineGutterRulerView?
    let dimCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    var currentAnnotations = CodeLineAnnotations()
    var selectedLanguage: CodeLanguage = .auto
    var lastKnownCode = ""
    var lastKnownTitle = ""
    var dismissedDiffBanner = false
    var isUpdatingProgrammatically = false

    var onDocumentChanged: (
        (
            _ code: String,
            _ title: String,
            _ language: CodeLanguage,
            _ annotations: CodeLineAnnotations,
            _ isCodeEdit: Bool
        ) -> Void
    )?
    var onDropFileURLs: (([URL]) -> Void)? {
        didSet { textView.onDropFileURLs = onDropFileURLs }
    }

    var currentCode: String { textView.string }
    var currentTitle: String { titleField.currentEditor()?.string ?? titleField.stringValue }
    var currentLanguage: CodeLanguage { selectedLanguage }
    var annotations: CodeLineAnnotations { currentAnnotations }

    // 测试可观测入口
    var editorTextView: CodeEditorTextView { textView }
    var gutterRulerView: CodeLineGutterRulerView? { gutterView }
    var diffBannerView: NSView { diffBanner }
    var hideDiffToggleButton: NSButton { hideDiffCheckbox }
    var dimToggleButton: NSButton { dimCheckbox }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
        registerUndoObservers()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func focusEditor() {
        window?.makeFirstResponder(textView)
    }

    func applyDocument(_ document: CodeCardDocument) {
        isUpdatingProgrammatically = true
        defer { isUpdatingProgrammatically = false }

        if textView.string != document.code {
            textView.breakUndoCoalescing()
            textView.undoManager?.removeAllActions()
            textView.string = document.code
            dismissedDiffBanner = false
        }
        lastKnownCode = document.code
        lastKnownTitle = document.title
        titleField.stringValue = document.title
        selectedLanguage = document.language
        currentAnnotations = document.annotations
        syncAnnotationControls()
        updateLanguagePopupTitles(resolved: document.resolvedLanguage)
        updateDiffBannerVisibility()
        syncGutter()
    }

    func updateResolvedLanguage(_ resolved: CodeLanguage) {
        updateLanguagePopupTitles(resolved: resolved)
    }

    func controlTextDidChange(_: Notification) {
        guard !isUpdatingProgrammatically else { return }
        syncTitleIfChanged()
    }

    func textDidChange(_: Notification) {
        guard !isUpdatingProgrammatically else { return }
        syncCodeIfChanged()
    }

    func triggerClearMarks() { clearLineMarksClicked() }
    func triggerApplyDetectedDiff() { applyDetectedDiffClicked() }
    func triggerDismissDiffBanner() { dismissDiffBannerClicked() }

    private func registerUndoObservers() {
        let center = NotificationCenter.default
        if let storage = textView.textStorage {
            center.addObserver(
                self,
                selector: #selector(handleTextStorageEdited(_:)),
                name: NSTextStorage.didProcessEditingNotification,
                object: storage
            )
        }
        center.addObserver(
            self,
            selector: #selector(handleUndoRedoNotification),
            name: .NSUndoManagerDidUndoChange,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleUndoRedoNotification),
            name: .NSUndoManagerDidRedoChange,
            object: nil
        )
    }

    private func buildUI() {
        let topBar = buildTopBar()
        let banner = buildDiffBanner()
        configureScrollAndEditor()
        let bottomControls = buildAnnotationToolbar()

        let stack = NSStackView(views: [topBar, banner, scrollView, bottomControls])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            topBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            banner.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bottomControls.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func buildTopBar() -> NSStackView {
        titleField.placeholderString = L10n.tr("codeCard.title.placeholder", fallback: "窗口标题 / 文件名（如 main.swift）")
        titleField.font = .systemFont(ofSize: 12)
        titleField.delegate = self

        languagePopup.controlSize = .small
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)
        languagePopup.widthAnchor.constraint(equalToConstant: 140).isActive = true
        for lang in CodeLanguage.allCases {
            languagePopup.addItem(withTitle: lang.displayName)
            languagePopup.lastItem?.representedObject = lang.rawValue
        }

        let row = NSStackView(views: [titleField, languagePopup])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        return row
    }

    private func buildDiffBanner() -> NSStackView {
        let label = NSTextField(labelWithString: L10n.tr("codeCard.diff.detected", fallback: "检测到 Git Diff"))
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .labelColor

        let applyButton = NSButton(
            title: L10n.tr("codeCard.diff.apply", fallback: "应用标记"),
            target: self,
            action: #selector(applyDetectedDiffClicked)
        )
        applyButton.bezelStyle = .rounded
        applyButton.controlSize = .mini

        let dismissButton = NSButton(title: "×", target: self, action: #selector(dismissDiffBannerClicked))
        dismissButton.bezelStyle = .inline
        dismissButton.controlSize = .mini

        diffBanner.setViews([label, applyButton, NSView(), dismissButton], in: .leading)
        diffBanner.orientation = .horizontal
        diffBanner.spacing = 8
        diffBanner.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        diffBanner.wantsLayer = true
        diffBanner.layer?.cornerRadius = 6
        diffBanner.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        diffBanner.isHidden = true
        return diffBanner
    }

    private func configureScrollAndEditor() {
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.isHorizontallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.delegate = self

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        scrollView.documentView = textView

        let gutter = CodeLineGutterRulerView(scrollView: scrollView, orientation: .verticalRuler, textView: textView)
        gutter.onApplyAnnotation = { [weak self] kind, lines in
            self?.applyGutterAction(kind, lines: lines)
        }
        gutter.selectedLinesProvider = { [weak self] in
            self?.selectedLineIndices() ?? []
        }
        scrollView.verticalRulerView = gutter
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        gutterView = gutter
    }

    private func buildAnnotationToolbar() -> NSStackView {
        let buttonsRow = NSStackView(views: [
            makeToolbarButton(
                title: L10n.tr("codeCard.line.highlight", fallback: "高亮"),
                action: #selector(toggleHighlightClicked)
            ),
            makeToolbarButton(
                title: L10n.tr("codeCard.line.blur", fallback: "模糊"),
                action: #selector(toggleBlurClicked)
            ),
            makeToolbarButton(title: "Diff +", action: #selector(toggleDiffAddClicked)),
            makeToolbarButton(title: "Diff -", action: #selector(toggleDiffRemoveClicked)),
            makeToolbarButton(
                title: L10n.tr("codeCard.line.clear", fallback: "清除"),
                action: #selector(clearLineMarksClicked)
            )
        ])
        buttonsRow.orientation = .horizontal
        buttonsRow.spacing = 4
        buttonsRow.alignment = .centerY

        dimCheckbox.title = L10n.tr("codeCard.line.dimOthers", fallback: "其余变暗")
        dimCheckbox.controlSize = .small
        dimCheckbox.target = self
        dimCheckbox.action = #selector(dimUnfocusedToggled)

        hideDiffCheckbox.title = L10n.tr("codeCard.diff.hideMarkers", fallback: "隐藏 +/-")
        hideDiffCheckbox.controlSize = .small
        hideDiffCheckbox.target = self
        hideDiffCheckbox.action = #selector(hideDiffMarkersToggled)

        let togglesRow = NSStackView(views: [dimCheckbox, hideDiffCheckbox])
        togglesRow.orientation = .horizontal
        togglesRow.spacing = 10
        togglesRow.alignment = .centerY

        let container = NSStackView(views: [buttonsRow, togglesRow])
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 4
        return container
    }

    private func makeToolbarButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }
}
