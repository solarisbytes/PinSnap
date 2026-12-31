import Cocoa

@MainActor
final class SettingsSaveTabView: NSView, NSTextFieldDelegate {
    private let pathLabel = NSTextField(labelWithString: "")
    private let clearDirectoryButton = NSButton(title: L10n.tr("settings.save.clear"), target: nil, action: nil)
    private let chooseDirectoryButton = NSButton(
        title: L10n.tr("settings.save.chooseDirectory"),
        target: nil,
        action: nil
    )
    private let formatPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let qualitySlider = NSSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let qualityValueLabel = SettingsFormSupport.makeValueLabel("—")
    private let preferHDRHEICSwitch = SettingsFormSupport.makeSwitch()
    private let templateField = NSTextField(string: SaveFileNameTemplate.defaultTemplate)
    private let previewLabel = NSTextField(labelWithString: "")
    private let autoSaveSwitch = SettingsFormSupport.makeSwitch()
    private var qualityRow: NSView?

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
        titleLabel.textColor = .labelColor
        pathLabel.font = .systemFont(ofSize: 11.5)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let textStack = NSStackView(views: [titleLabel, pathLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        UIComponentFactory.styleRoundedButton(chooseDirectoryButton, controlSize: .small)
        chooseDirectoryButton.target = self
        chooseDirectoryButton.action = #selector(chooseDirectoryClicked)
        UIComponentFactory.styleRoundedButton(clearDirectoryButton, controlSize: .small)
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
            controlSize: .regular
        )
        formatPopUp.setAccessibilityLabel(L10n.tr("settings.save.defaultFormat"))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.defaultFormat"),
            trailing: formatPopUp
        ))

        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged)
        qualitySlider.isContinuous = true
        qualitySlider.translatesAutoresizingMaskIntoConstraints = false
        qualitySlider.widthAnchor.constraint(equalToConstant: 148).isActive = true
        qualitySlider.setAccessibilityLabel(L10n.tr("settings.save.quality"))
        qualityValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let qualityControl = UIComponentFactory.row([qualitySlider, qualityValueLabel], spacing: 8)
        let qualityRow = SettingsFormSupport.makeSettingRow(
            title: L10n.tr("settings.save.quality"),
            trailing: qualityControl
        )
        self.qualityRow = qualityRow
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
        templateField.translatesAutoresizingMaskIntoConstraints = false
        templateField.setAccessibilityIdentifier("settings.fileNameTemplate")
        templateField.setAccessibilityLabel(L10n.tr("settings.save.fileNameTemplate"))

        let titleLabel = NSTextField(labelWithString: L10n.tr("settings.save.fileNameTemplate"))
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        let noteLabel = NSTextField(wrappingLabelWithString: L10n.tr("settings.save.templateNote"))
        noteLabel.font = .systemFont(ofSize: 11.5)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        previewLabel.font = .systemFont(ofSize: 11.5)
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.lineBreakMode = .byTruncatingMiddle

        let block = NSStackView(views: [titleLabel, noteLabel, templateField, previewLabel])
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 7
        block.translatesAutoresizingMaskIntoConstraints = false
        templateField.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
        card.addRow(block, insetVertical: 13)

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
            pathLabel.textColor = .secondaryLabelColor
            clearDirectoryButton.isHidden = false
            clearDirectoryButton.isEnabled = true
        } else {
            pathLabel.stringValue = L10n.tr("settings.save.notConfigured")
            pathLabel.toolTip = nil
            pathLabel.textColor = .secondaryLabelColor
            clearDirectoryButton.isHidden = true
            clearDirectoryButton.isEnabled = false
        }
    }

    private func updateFormatDependentControls() {
        let format = currentFormat
        let supportsQuality = format.supportsQuality
        qualitySlider.isEnabled = supportsQuality
        qualityRow?.alphaValue = supportsQuality ? 1 : 0.55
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
        previewLabel.stringValue = L10n.format("settings.save.preview", sampleName)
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
