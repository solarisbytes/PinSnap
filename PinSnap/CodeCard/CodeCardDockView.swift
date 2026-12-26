import AppKit

/// Floating Ray.so-style bottom pill dock containing high-frequency controls plus
/// a Pin icon button and primary Copy split button (Copy | chevron).
@MainActor
final class CodeCardDockView: NSVisualEffectView, NSPopoverDelegate {
    let themePopup = NSPopUpButton()
    let bgSwatchButton = CodeCardMiniBackgroundButton()
    let chromeButton = NSButton()
    let paddingControl = NSSegmentedControl(
        labels: ["16", "32", "48", "64"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    let languagePopup = NSPopUpButton()
    let moreButton = NSButton()
    let pinButton = NSButton()
    let copyButton = NSButton()
    let exportMenuButton = NSButton()

    let backgroundPopover = NSPopover()
    let backgroundPopoverController = CodeCardBackgroundPopoverController()
    let morePopover = NSPopover()
    let morePopoverController = CodeCardMorePopoverController()

    var currentStyle: CodeCardStyle = .default
    var currentAnnotations = CodeLineAnnotations()
    var selectedLanguage: CodeLanguage = .auto
    var isSyncing = false

    var onStyleChanged: ((CodeCardStyle) -> Void)?
    var onLanguageChanged: ((CodeLanguage) -> Void)?
    var onAnnotationAction: ((CodeGutterAction) -> Void)?
    var onCopyImage: (() -> Void)?
    var onPinImage: (() -> Void)?
    var onSaveImage: (() -> Void)?
    var onQuickSaveImage: (() -> Void)?

    // Test observability hooks
    var fontPopup: NSPopUpButton { morePopoverController.fontFamilyPopup }
    var colorWell: NSColorWell { backgroundPopoverController.solidColorWell }
    var paddingPopup: NSPopUpButton { morePopoverController.paddingPopup }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
        configurePopovers()
        apply(style: .default, language: .auto, resolvedLanguage: .auto, annotations: CodeLineAnnotations())
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func apply(
        style: CodeCardStyle,
        language: CodeLanguage,
        resolvedLanguage: CodeLanguage,
        annotations: CodeLineAnnotations
    ) {
        isSyncing = true
        defer { isSyncing = false }
        currentStyle = style
        currentAnnotations = annotations
        selectedLanguage = language

        selectItem(in: themePopup, rawValue: style.themeID.rawValue)
        bgSwatchButton.backgroundStyle = style.backgroundStyle
        updateChromeButtonIcon(style.windowChromeStyle)
        syncPaddingSegment(style.padding)
        updateLanguagePopup(resolved: resolvedLanguage)

        backgroundPopoverController.applyStyle(style)
        morePopoverController.apply(style: style, annotations: annotations)
    }

    func updateMetaText(_ text: String) {
        morePopoverController.updateMetaText(text)
    }

    func cleanup() {
        if backgroundPopover.isShown { backgroundPopover.performClose(nil) }
        if morePopover.isShown { morePopover.performClose(nil) }
        backgroundPopoverController.cleanup()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
    }

    func popoverDidClose(_ notification: Notification) {
        if (notification.object as? NSPopover) === backgroundPopover {
            backgroundPopoverController.solidColorWell.deactivate()
        }
    }

    private func buildUI() {
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = false
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = 16
        layer?.shadowOffset = CGSize(width: 0, height: -4)

        let row = NSStackView(views: [
            configureThemePopup(),
            configureBackgroundButton(),
            configureChromeButton(),
            configurePaddingControl(),
            configureLanguagePopup(),
            configureMoreButton(),
            makeDivider(),
            configurePinButton(),
            makeSplitCopyButton()
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 7
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            heightAnchor.constraint(equalToConstant: 42)
        ])
    }

    private func configurePopovers() {
        backgroundPopover.behavior = .transient
        backgroundPopover.delegate = self
        backgroundPopover.contentViewController = backgroundPopoverController
        backgroundPopoverController.loadViewIfNeeded()
        backgroundPopoverController.onStyleChanged = { [weak self] updated in
            guard let self else { return }
            currentStyle = updated
            bgSwatchButton.backgroundStyle = updated.backgroundStyle
            morePopoverController.apply(style: updated, annotations: currentAnnotations)
            onStyleChanged?(updated)
        }

        morePopover.behavior = .transient
        morePopover.contentViewController = morePopoverController
        morePopoverController.loadViewIfNeeded()
        morePopoverController.onStyleChanged = { [weak self] updated in
            guard let self else { return }
            currentStyle = updated
            syncPaddingSegment(updated.padding)
            backgroundPopoverController.applyStyle(updated)
            onStyleChanged?(updated)
        }
        morePopoverController.onAnnotationAction = { [weak self] action in
            self?.onAnnotationAction?(action)
        }
    }

    private func configureThemePopup() -> NSPopUpButton {
        themePopup.controlSize = .small
        themePopup.target = self
        themePopup.action = #selector(themeChanged)
        themePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 118).isActive = true
        for id in CodeCardThemeID.allCases {
            themePopup.addItem(withTitle: id.displayName)
            themePopup.lastItem?.representedObject = id.rawValue
        }
        return themePopup
    }

    private func configureBackgroundButton() -> NSButton {
        bgSwatchButton.target = self
        bgSwatchButton.action = #selector(toggleBackgroundPopover)
        bgSwatchButton.toolTip = L10n.tr("codeCard.dock.background")
        bgSwatchButton.setAccessibilityLabel(L10n.tr("codeCard.dock.background"))
        return bgSwatchButton
    }

    private func configureChromeButton() -> NSButton {
        chromeButton.isBordered = false
        chromeButton.target = self
        chromeButton.action = #selector(cycleChromeStyle)
        chromeButton.widthAnchor.constraint(equalToConstant: 26).isActive = true
        chromeButton.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return chromeButton
    }

    private func configurePaddingControl() -> NSSegmentedControl {
        paddingControl.controlSize = .small
        paddingControl.segmentStyle = .rounded
        paddingControl.target = self
        paddingControl.action = #selector(paddingSegmentChanged)
        paddingControl.toolTip = L10n.tr("codeCard.style.padding")
        return paddingControl
    }

    private func configureLanguagePopup() -> NSPopUpButton {
        languagePopup.controlSize = .small
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)
        languagePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 116).isActive = true
        for lang in CodeLanguage.allCases {
            languagePopup.addItem(withTitle: lang.displayName)
            languagePopup.lastItem?.representedObject = lang.rawValue
        }
        return languagePopup
    }

    private func configureMoreButton() -> NSButton {
        moreButton.image = NSImage(
            systemSymbolName: "ellipsis.circle",
            accessibilityDescription: L10n.tr("codeCard.dock.more")
        )
        moreButton.isBordered = false
        moreButton.target = self
        moreButton.action = #selector(toggleMorePopover)
        moreButton.toolTip = L10n.tr("codeCard.dock.more")
        moreButton.widthAnchor.constraint(equalToConstant: 26).isActive = true
        moreButton.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return moreButton
    }

    private func makeDivider() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.cgColor
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return line
    }

    private func configurePinButton() -> NSButton {
        pinButton.image = NSImage(
            systemSymbolName: "pin",
            accessibilityDescription: L10n.tr("codeCard.action.pin")
        )
        pinButton.isBordered = false
        pinButton.target = self
        pinButton.action = #selector(pinClicked)
        pinButton.toolTip = L10n.tr("codeCard.action.pin")
        pinButton.widthAnchor.constraint(equalToConstant: 26).isActive = true
        pinButton.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return pinButton
    }

    private func makeSplitCopyButton() -> NSView {
        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        pill.layer?.cornerRadius = 7

        copyButton.title = L10n.tr("codeCard.action.copyShort")
        copyButton.font = .systemFont(ofSize: 12, weight: .semibold)
        copyButton.contentTintColor = .white
        copyButton.isBordered = false
        copyButton.target = self
        copyButton.action = #selector(copyClicked)
        copyButton.toolTip = L10n.tr("codeCard.action.copy")

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor

        exportMenuButton.image = NSImage(
            systemSymbolName: "chevron.down",
            accessibilityDescription: L10n.tr("codeCard.action.moreExports")
        )
        exportMenuButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        exportMenuButton.contentTintColor = .white
        exportMenuButton.isBordered = false
        exportMenuButton.target = self
        exportMenuButton.action = #selector(showExportMenu)
        exportMenuButton.toolTip = L10n.tr("codeCard.action.moreExports")

        for sub in [copyButton, separator, exportMenuButton] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(sub)
        }
        NSLayoutConstraint.activate([
            pill.heightAnchor.constraint(equalToConstant: 26),
            copyButton.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            copyButton.topAnchor.constraint(equalTo: pill.topAnchor),
            copyButton.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: copyButton.trailingAnchor, constant: 8),
            separator.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            separator.widthAnchor.constraint(equalToConstant: 1),
            separator.heightAnchor.constraint(equalToConstant: 14),
            exportMenuButton.leadingAnchor.constraint(equalTo: separator.trailingAnchor),
            exportMenuButton.trailingAnchor.constraint(equalTo: pill.trailingAnchor),
            exportMenuButton.topAnchor.constraint(equalTo: pill.topAnchor),
            exportMenuButton.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
            exportMenuButton.widthAnchor.constraint(equalToConstant: 22)
        ])
        return pill
    }
}
