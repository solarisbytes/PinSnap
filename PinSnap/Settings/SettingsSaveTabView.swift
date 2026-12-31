import Cocoa

@MainActor
final class SettingsSaveTabView: NSView, NSTextFieldDelegate {
    private let pathLabel = NSTextField(labelWithString: "")
    private let clearDirectoryButton = SettingsButton(title: L10n.tr("settings.save.clear"), style: .smallPlain)
    private let chooseDirectoryButton = SettingsButton(title: L10n.tr("settings.save.chooseDirectory"), style: .small)
    private let formatPopUp = SettingsPopUpButton(frame: .zero, pullsDown: false)
    private let qualitySlider = SettingsSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let qualityValueLabel = SettingsFormSupport.makeValueLabel("—")
    private let preferHDRHEICSwitch = SettingsFormSupport.makeSwitch()
    private let templateField = SettingsTextField(string: SaveFileNameTemplate.defaultTemplate, height: 28)
    private let previewLabel = NSTextField(labelWithString: "")
    private let autoSaveSwitch = SettingsFormSupport.makeSwitch()
    private var qualityTitleLabel: NSTextField?

    private let supportedFormats: [ImageExportFormat]
    private var currentDirectoryDisplayPath: String?
    private(set) var directoryChange: SaveDirectoryChange = .unchanged
    private var isApplyingState = false

    var onChange: (() -> Void)?
    /// Test-injectable directory selection callback to avoid presenting a real NSOpenPanel.
    var directoryPicker: (@MainActor () -> URL?)?

    var preferences: SavePreferences {
        get {
            SavePreferences(
                defaultFormat: currentFormat,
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
            isApplyingState = true
            defer { isApplyingState = false }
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

    func consumeDirectoryChange() {
        directoryChange = .unchanged
    }

    func commitPendingEdits() {
        updatePreview()
        notifyChange()
    }

    private func buildUI() {
        let form = SettingsFormSupport.makeScrollableForm()
        SettingsFormSupport.installScrollableForm(form, in: self)
        let stack = form.stack

        SettingsFormSupport.addFullWidth(buildLocationSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildFormatSection(), to: stack)
        SettingsFormSupport.addFullWidth(buildNamingSection(), to: stack)
    }

    private func buildLocationSection() -> NSStackView {
        let card = SettingsCardView()

        let titleLabel = NSTextField(labelWithString: L10n.tr("settings.save.defaultDirectory"))
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = SettingsPalette.label
        pathLabel.font = .systemFont(ofSize: 11.5)
        pathLabel.textColor = SettingsPalette.secondary
        pathLabel.lineBreakMode = .byTruncatingTail
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 310).isActive = true
        let textStack = NSStackView(views: [titleLabel, pathLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        chooseDirectoryButton.target = self
        chooseDirectoryButton.action = #selector(chooseDirectoryClicked)
        clearDirectoryButton.target = self
        clearDirectoryButton.action = #selector(clearDirectoryClicked)

        let trailing = UIComponentFactory.row([clearDirectoryButton, chooseDirectoryButton], spacing: 8)
        card.addRow(SettingsFormSupport.makeRow(textContent: textStack, trailing: trailing))
        updateDirectoryUI()
        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.saveLocation"), card: card)
    }

    private func buildFormatSection() -> NSStackView {
        let card = SettingsCardView()

        UIComponentFactory.configurePopup(
            formatPopUp,
            options: supportedFormats.map { ($0.displayTitle, $0.rawValue) },
            target: self,
            action: #selector(formatChanged),
            controlSize: nil
        )
        formatPopUp.setAccessibilityLabel(L10n.tr("settings.save.defaultFormat"))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.defaultFormat"),
            trailing: formatPopUp
        ))

        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged)
        qualitySlider.isContinuous = true
        qualitySlider.widthAnchor.constraint(equalToConstant: 148).isActive = true
        qualitySlider.setAccessibilityLabel(L10n.tr("settings.save.quality"))
        qualityValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let qualityControl = UIComponentFactory.row([qualitySlider, qualityValueLabel], spacing: 8)
        let qualityTitle = NSTextField(labelWithString: L10n.tr("settings.save.quality"))
        qualityTitle.font = .systemFont(ofSize: 13)
        qualityTitle.textColor = SettingsPalette.label
        qualityTitleLabel = qualityTitle
        let qualityText = NSStackView(views: [qualityTitle])
        qualityText.orientation = .vertical
        qualityText.alignment = .leading
        qualityText.spacing = 2
        let qualityRow = SettingsFormSupport.makeRow(
            textContent: qualityText,
            trailing: qualityControl
        )
        card.addRow(qualityRow)

        preferHDRHEICSwitch.target = self
        preferHDRHEICSwitch.action = #selector(preferHDRHEICToggled)
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.preferHDRHEIC"),
            subtitle: L10n.tr("settings.save.preferHDRHEICNote"),
            trailing: preferHDRHEICSwitch
        ))

        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.format"), card: card)
    }

    private func buildNamingSection() -> NSStackView {
        let card = SettingsCardView()

        templateField.delegate = self
        templateField.target = self
        templateField.action = #selector(templateCommitted)
        templateField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        templateField.setAccessibilityIdentifier("settings.fileNameTemplate")
        templateField.setAccessibilityLabel(L10n.tr("settings.save.fileNameTemplate"))

        let titleLabel = NSTextField(labelWithString: L10n.tr("settings.save.fileNameTemplate"))
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = SettingsPalette.label
        let noteLabel = NSTextField(wrappingLabelWithString: L10n.tr("settings.save.templateNote"))
        noteLabel.font = .systemFont(ofSize: 11.5)
        noteLabel.textColor = SettingsPalette.secondary
        noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        previewLabel.font = .systemFont(ofSize: 11.5)
        previewLabel.textColor = SettingsPalette.secondary
        previewLabel.lineBreakMode = .byTruncatingMiddle

        let block = NSStackView(views: [titleLabel, noteLabel, templateField, previewLabel])
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 7
        block.translatesAutoresizingMaskIntoConstraints = false
        templateField.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
        card.addRow(block, insetVertical: 13, minimumHeight: nil)

        autoSaveSwitch.target = self
        autoSaveSwitch.action = #selector(autoSaveToggled)
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.autoSave"),
            subtitle: L10n.tr("settings.save.autoSaveNote"),
            trailing: autoSaveSwitch
        ))

        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.namingAndAutoSave"), card: card)
    }

    private func updateDirectoryUI() {
        if let path = currentDirectoryDisplayPath, !path.isEmpty {
            pathLabel.stringValue = path
            pathLabel.toolTip = path
            pathLabel.textColor = SettingsPalette.secondary
            clearDirectoryButton.isHidden = false
            clearDirectoryButton.isEnabled = true
        } else {
            pathLabel.stringValue = L10n.tr("settings.save.notConfigured")
            pathLabel.toolTip = nil
            pathLabel.textColor = SettingsPalette.secondary
            clearDirectoryButton.isHidden = true
            clearDirectoryButton.isEnabled = false
        }
    }

    private func updateFormatDependentControls() {
        let format = currentFormat
        let supportsQuality = format.supportsQuality
        qualitySlider.isEnabled = supportsQuality
        qualityTitleLabel?.textColor = supportsQuality ? SettingsPalette.label : SettingsPalette.secondary
        qualityValueLabel.stringValue = supportsQuality ? "\(Int(qualitySlider.doubleValue.rounded()))%" : "—"
    }

    private var currentFormat: ImageExportFormat {
        let raw = formatPopUp.selectedItem?.representedObject as? String
        return raw.flatMap(ImageExportFormat.init(rawValue:))
            .flatMap { supportedFormats.contains($0) ? $0 : nil } ?? .png
    }

    private func updatePreview() {
        let sampleName = SaveFileNameTemplate.fileName(
            template: templateField.stringValue,
            format: currentFormat,
            counter: 1
        )
        let text = L10n.format("settings.save.preview", sampleName)
        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5),
                .foregroundColor: SettingsPalette.secondary
            ]
        )
        if let range = text.range(of: sampleName) {
            let nsRange = NSRange(range, in: text)
            attributed.addAttributes([
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: SettingsPalette.label
            ], range: nsRange)
        }
        previewLabel.attributedStringValue = attributed
    }

    private func notifyChange() {
        guard !isApplyingState else { return }
        onChange?()
    }

    func controlTextDidChange(_: Notification) {
        guard !isApplyingState else { return }
        updatePreview()
    }

    func controlTextDidEndEditing(_: Notification) {
        guard !isApplyingState else { return }
        commitPendingEdits()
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
        guard let chosenURL, chosenURL.isFileURL else { return }
        directoryChange = .set(chosenURL)
        currentDirectoryDisplayPath = chosenURL.path
        updateDirectoryUI()
        notifyChange()
    }

    @objc
    private func clearDirectoryClicked() {
        directoryChange = .clear
        currentDirectoryDisplayPath = nil
        updateDirectoryUI()
        notifyChange()
    }

    @objc
    private func formatChanged() {
        updateFormatDependentControls()
        updatePreview()
        notifyChange()
    }

    @objc
    private func qualityChanged() {
        qualityValueLabel.stringValue = "\(Int(qualitySlider.doubleValue.rounded()))%"
        notifyChange()
    }

    @objc
    private func preferHDRHEICToggled() {
        notifyChange()
    }

    @objc
    private func templateCommitted() {
        updatePreview()
        notifyChange()
    }

    @objc
    private func autoSaveToggled() {
        notifyChange()
    }
}
