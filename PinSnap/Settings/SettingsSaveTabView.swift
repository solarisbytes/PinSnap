import Cocoa

@MainActor
final class SettingsSaveTabView: NSView, NSTextFieldDelegate {
    private let directoryLabel = UIComponentFactory.label(
        L10n.tr("settings.save.notConfigured"),
        fontSize: 12,
        weight: .regular,
        color: .secondaryLabelColor
    )
    private let clearDirectoryButton = NSButton(title: L10n.tr("settings.save.clear"), target: nil, action: nil)
    private let formatPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let qualitySlider = NSSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let qualityValueLabel = NSTextField(labelWithString: "90%")
    private let templateField = NSTextField(string: SaveFileNameTemplate.defaultTemplate)
    private let previewLabel = UIComponentFactory.label(
        "",
        fontSize: 11.5,
        weight: .regular,
        color: .secondaryLabelColor
    )
    private let autoSaveSwitch = SettingsFormSupport.makeSwitch()
    private let preferHDRHEICSwitch = SettingsFormSupport.makeSwitch()

    private let supportedFormats: [ImageExportFormat]
    private var currentDirectoryDisplayPath: String?
    private(set) var directoryChange: SaveDirectoryChange = .unchanged
    var onStatusMessage: ((String) -> Void)?

    /// Test-injectable directory selection callback to avoid presenting a real NSOpenPanel.
    var directoryPicker: (@MainActor () -> URL?)?

    var preferences: SavePreferences {
        get {
            let raw = formatPopUp.selectedItem?.representedObject as? String
            let format = raw.flatMap(ImageExportFormat.init(rawValue:))
                .flatMap { supportedFormats.contains($0) ? $0 : nil } ?? .png
            return SavePreferences(
                defaultFormat: format,
                compressionQuality: SavePreferences.clampedQuality(qualitySlider.doubleValue / 100),
                fileNameTemplate: templateField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? SaveFileNameTemplate.defaultTemplate
                    : templateField.stringValue,
                autoSaveEnabled: autoSaveSwitch.state == .on,
                preferHDRHEIC: preferHDRHEICSwitch.state == .on,
                defaultDirectoryDisplayPath: currentDirectoryDisplayPath
            )
        }
        set {
            directoryChange = .unchanged
            currentDirectoryDisplayPath = newValue.defaultDirectoryDisplayPath
            updateDirectoryUI()
            let targetFormat = supportedFormats.contains(newValue.defaultFormat) ? newValue.defaultFormat : .png
            UIComponentFactory.selectPopupItem(
                formatPopUp,
                rawValue: targetFormat.rawValue,
                fallbackFirst: true
            )
            let percent = (SavePreferences.clampedQuality(newValue.compressionQuality) * 100).rounded()
            qualitySlider.doubleValue = percent
            qualityValueLabel.stringValue = "\(Int(percent))%"
            templateField.stringValue = newValue.fileNameTemplate
            autoSaveSwitch.state = newValue.autoSaveEnabled ? .on : .off
            preferHDRHEICSwitch.state = newValue.preferHDRHEIC ? .on : .off
            updateFormatDependentControls()
            updatePreview()
        }
    }

    init(savePreferencesStore: SavePreferencesStore) {
        let formats = ImageExportFormat.supportedFormats
        supportedFormats = formats.isEmpty ? [.png] : formats
        super.init(frame: .zero)
        buildUI()
        preferences = savePreferencesStore.load()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func buildUI() {
        let stack = SettingsFormSupport.makeFormStack(
            in: self,
            spacing: SettingsDesignSystem.sectionSpacing,
            inset: 18,
            scrollable: true
        )

        SettingsFormSupport.addFullWidth(buildLocationSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildFormatSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildNamingSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildAutomationSection(), to: stack)
    }

    private func buildLocationSection() -> NSStackView {
        let card = SettingsCardView()

        directoryLabel.lineBreakMode = .byTruncatingMiddle
        directoryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let pathBox = makeTintedPillBox(containing: directoryLabel, verticalPadding: 6)

        let chooseButton = NSButton(
            title: L10n.tr("settings.save.chooseDirectory"),
            target: self,
            action: #selector(chooseDirectoryClicked)
        )
        UIComponentFactory.styleRoundedButton(chooseButton, controlSize: .small)

        UIComponentFactory.styleRoundedButton(clearDirectoryButton, controlSize: .small)
        clearDirectoryButton.target = self
        clearDirectoryButton.action = #selector(clearDirectoryClicked)

        let buttons = UIComponentFactory.row([chooseButton, clearDirectoryButton], spacing: 8)
        let titleHeader = SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.defaultDirectory"),
            subtitle: L10n.tr("settings.save.quickSaveNote"),
            trailing: buttons
        )

        let content = NSStackView(views: [titleHeader, pathBox])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        titleHeader.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        pathBox.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        card.addRow(content)

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.saveLocation"),
            symbol: "folder",
            card: card
        )
    }

    private func buildFormatSection() -> NSStackView {
        let card = SettingsCardView()

        UIComponentFactory.configurePopup(
            formatPopUp,
            options: supportedFormats.map { ($0.displayTitle, $0.rawValue) },
            target: self,
            action: #selector(formatChanged),
            controlSize: .regular
        )
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.defaultFormat"),
            trailing: formatPopUp
        ))

        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged)
        qualitySlider.translatesAutoresizingMaskIntoConstraints = false
        qualitySlider.widthAnchor.constraint(equalToConstant: 168).isActive = true
        qualityValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        qualityValueLabel.alignment = .right
        qualityValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let qualityControl = UIComponentFactory.row([qualitySlider, qualityValueLabel], spacing: 8)
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.quality"),
            trailing: qualityControl
        ))

        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.preferHDRHEIC"),
            subtitle: L10n.tr("settings.save.preferHDRHEICNote"),
            trailing: preferHDRHEICSwitch
        ))

        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.format"),
            symbol: "photo",
            card: card
        )
    }

    private func buildNamingSection() -> NSStackView {
        let card = SettingsCardView()

        templateField.delegate = self
        templateField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        templateField.translatesAutoresizingMaskIntoConstraints = false

        previewLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        previewLabel.lineBreakMode = .byTruncatingMiddle
        let previewBox = makeTintedPillBox(containing: previewLabel, verticalPadding: 5)

        let note = UIComponentFactory.noteLabel(L10n.tr("settings.save.templateNote"))
        let content = NSStackView(views: [templateField, previewBox, note])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        templateField.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        previewBox.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        note.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        card.addRow(content)

        return SettingsFormSupport.makeSection(
            title: SettingsFormSupport.cleanLabelTitle(L10n.tr("settings.save.fileNameTemplate")),
            symbol: "doc.text",
            card: card
        )
    }

    private func buildAutomationSection() -> NSStackView {
        let card = SettingsCardView()
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.autoSaveNote"),
            trailing: autoSaveSwitch
        ))
        return SettingsFormSupport.makeSection(
            title: L10n.tr("settings.section.automation"),
            symbol: "arrow.triangle.2.circlepath",
            card: card
        )
    }

    private func makeTintedPillBox(containing label: NSTextField, verticalPadding: CGFloat) -> NSView {
        let box = SettingsThemedView(
            cornerRadius: 6,
            backgroundColor: { NSColor.labelColor.withAlphaComponent(0.05) }
        )
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: verticalPadding),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -verticalPadding)
        ])
        return box
    }

    private func updateDirectoryUI() {
        if let path = currentDirectoryDisplayPath, !path.isEmpty {
            directoryLabel.stringValue = path
            directoryLabel.textColor = .labelColor
            directoryLabel.toolTip = path
            clearDirectoryButton.isEnabled = true
        } else {
            directoryLabel.stringValue = L10n.tr("settings.save.notConfigured")
            directoryLabel.textColor = .secondaryLabelColor
            directoryLabel.toolTip = nil
            clearDirectoryButton.isEnabled = false
        }
    }

    private func updateFormatDependentControls() {
        let supportsQuality = preferences.defaultFormat.supportsQuality
        qualitySlider.isEnabled = supportsQuality
        qualityValueLabel.textColor = supportsQuality ? .labelColor : .tertiaryLabelColor
    }

    private func updatePreview() {
        let sampleName = SaveFileNameTemplate.fileName(
            template: templateField.stringValue,
            format: preferences.defaultFormat,
            counter: 1
        )
        previewLabel.stringValue = L10n.format("settings.save.preview", sampleName)
    }

    func controlTextDidChange(_: Notification) {
        updatePreview()
    }

    @objc
    private func chooseDirectoryClicked() {
        let chosenURL: URL?
        if let directoryPicker {
            chosenURL = directoryPicker()
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            panel.prompt = L10n.tr("settings.save.authorizeDirectory")
            panel.title = L10n.tr("settings.save.chooseDefaultDirectory")
            chosenURL = panel.runModal() == .OK ? panel.url : nil
        }
        guard let chosenURL else { return }
        guard chosenURL.isFileURL else {
            onStatusMessage?(L10n.tr("settings.save.invalidDirectory"))
            return
        }
        directoryChange = .set(chosenURL)
        currentDirectoryDisplayPath = chosenURL.path
        updateDirectoryUI()
        onStatusMessage?(L10n.tr("settings.save.authorizationPending"))
    }

    @objc
    private func clearDirectoryClicked() {
        directoryChange = .clear
        currentDirectoryDisplayPath = nil
        updateDirectoryUI()
        onStatusMessage?(L10n.tr("settings.save.clearPending"))
    }

    @objc
    private func formatChanged() {
        updateFormatDependentControls()
        updatePreview()
    }

    @objc
    private func qualityChanged() {
        qualityValueLabel.stringValue = "\(Int(qualitySlider.doubleValue.rounded()))%"
    }
}
