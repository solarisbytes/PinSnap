import AppKit

/// Bottom control bar for the code card window with native controls plus
/// a Pin button and a primary Copy split button (Copy | chevron).
@MainActor
final class CodeCardDockView: NSVisualEffectView, NSPopoverDelegate {
    let themePopup = NSPopUpButton()
    let backgroundSwitch = NSSwitch()
    let bgSwatchButton = CodeCardMiniBackgroundButton()
    let darkModeSwitch = NSSwitch()
    let lineNumbersSwitch = NSSwitch()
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
    var lastNonTransparentBackgroundStyle: CodeCardBackgroundStyle = .gradient(.hyper) {
        didSet {
            switch lastNonTransparentBackgroundStyle {
            case let .gradient(preset):
                backgroundPopoverController.lastGradientPreset = preset
            case let .solid(hex):
                backgroundPopoverController.lastSolidHex = hex
            case .transparent:
                break
            }
        }
    }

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
        syncBackgroundControls(style.backgroundStyle)
        syncDarkModeSwitch(style)
        lineNumbersSwitch.state = style.showLineNumbers ? .on : .off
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
        updateBorderColor()
    }

    private func updateBorderColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if (notification.object as? NSPopover) === backgroundPopover {
            backgroundPopoverController.solidColorWell.deactivate()
        }
    }

    private func buildUI() {
        HUDCardStyle.apply(to: self, cornerRadius: HUDStyle.Radius.large)
        updateBorderColor()
        HUDStyle.applyShadow(to: layer, opacity: 0.22, radius: 16, offsetY: -4)

        let row = NSStackView(views: [
            makeLabeledControl(L10n.tr("codeCard.dock.theme"), control: configureThemePopup()),
            makeLabeledControl(L10n.tr("codeCard.dock.background"), control: configureBackgroundControls()),
            makeLabeledControl(L10n.tr("codeCard.dock.darkMode"), control: configureDarkModeSwitch()),
            makeLabeledControl(L10n.tr("codeCard.style.lineNumbers"), control: configureLineNumbersSwitch()),
            makeLabeledControl(L10n.tr("codeCard.style.padding"), control: configurePaddingControl()),
            makeLabeledControl(L10n.tr("codeCard.dock.language"), control: configureLanguagePopup()),
            configureMoreButton(),
            makeDivider(),
            configurePinButton(),
            makeSplitCopyButton()
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            heightAnchor.constraint(equalToConstant: 56)
        ])
    }

    private func configurePopovers() {
        UtilityWindowSupport.configureTransientPopover(
            backgroundPopover,
            contentViewController: backgroundPopoverController,
            delegate: self
        )
        backgroundPopoverController.onStyleChanged = { [weak self] updated in
            guard let self else { return }
            currentStyle = updated
            syncBackgroundControls(updated.backgroundStyle)
            morePopoverController.apply(style: updated, annotations: currentAnnotations)
            onStyleChanged?(updated)
        }

        UtilityWindowSupport.configureTransientPopover(
            morePopover,
            contentViewController: morePopoverController
        )
        morePopoverController.onStyleChanged = { [weak self] updated in
            guard let self else { return }
            currentStyle = updated
            syncPaddingSegment(updated.padding)
            syncDarkModeSwitch(updated)
            backgroundPopoverController.applyStyle(updated)
            onStyleChanged?(updated)
        }
        morePopoverController.onAnnotationAction = { [weak self] action in
            self?.onAnnotationAction?(action)
        }
    }

    private func configureThemePopup() -> NSPopUpButton {
        UIComponentFactory.configurePopup(
            themePopup,
            options: CodeCardThemeID.allCases.map { ($0.displayName, $0.rawValue) },
            target: self,
            action: #selector(themeChanged),
            maxWidth: 108
        )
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
        UIComponentFactory.configurePopup(
            languagePopup,
            options: CodeLanguage.allCases.map { ($0.displayName, $0.rawValue) },
            target: self,
            action: #selector(languageChanged),
            maxWidth: 106
        )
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
        UIComponentFactory.verticalSeparator(color: .separatorColor, length: 28)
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
        let pill = SettingsThemedView(
            cornerRadius: HUDStyle.Radius.small,
            backgroundColor: { .controlAccentColor }
        )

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
