import Cocoa

@MainActor
final class SettingsSaveTabView: NSView, NSTextFieldDelegate {
    private let directoryLabel = UIComponentFactory.label(
        L10n.tr("settings.save.notConfigured"),
        fontSize: 13,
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
        fontSize: 11,
        weight: .regular,
        color: .secondaryLabelColor
    )
    private let dirNote = UIComponentFactory.noteLabel(
        L10n.tr("settings.save.quickSaveNote"),
        fontSize: 11,
        color: .secondaryLabelColor
    )
    private let autoSaveCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.save.autoSaveNote"),
        target: nil,
        action: nil
    )
    private let preferHDRHEICCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.save.preferHDRHEIC"),
        target: nil,
        action: nil
    )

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
                autoSaveEnabled: autoSaveCheckbox.state == .on,
                preferHDRHEIC: preferHDRHEICCheckbox.state == .on,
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
            autoSaveCheckbox.state = newValue.autoSaveEnabled ? .on : .off
            preferHDRHEICCheckbox.state = newValue.preferHDRHEIC ? .on : .off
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
        let stack = SettingsFormSupport.makeFormStack(in: self)

        stack.addArrangedSubview(buildDirectoryRow())
        SettingsFormSupport.addFullWidth(dirNote, to: stack)

        stack.addArrangedSubview(buildFormatRow())
        stack.addArrangedSubview(buildQualityRow())
        let templateSection = buildTemplateSection()
        stack.addArrangedSubview(templateSection)
        templateField.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.addArrangedSubview(autoSaveCheckbox)
        stack.addArrangedSubview(preferHDRHEICCheckbox)
        SettingsFormSupport.addFullWidth(
            UIComponentFactory.noteLabel(L10n.tr("settings.save.preferHDRHEICNote")),
            to: stack
        )
    }

    private func buildDirectoryRow() -> NSStackView {
        let label = UIComponentFactory.label(L10n.tr("settings.save.defaultDirectory"))

        directoryLabel.lineBreakMode = .byTruncatingMiddle
        directoryLabel.translatesAutoresizingMaskIntoConstraints = false
        directoryLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 210).isActive = true

        let chooseButton = NSButton(
            title: L10n.tr("settings.save.chooseDirectory"),
            target: self,
            action: #selector(chooseDirectoryClicked)
        )
        UIComponentFactory.styleRoundedButton(chooseButton)

        UIComponentFactory.styleRoundedButton(clearDirectoryButton)
        clearDirectoryButton.target = self
        clearDirectoryButton.action = #selector(clearDirectoryClicked)

        return UIComponentFactory.row([label, directoryLabel, chooseButton, clearDirectoryButton])
    }

    private func buildFormatRow() -> NSStackView {
        UIComponentFactory.configurePopup(
            formatPopUp,
            options: supportedFormats.map { ($0.displayTitle, $0.rawValue) },
            target: self,
            action: #selector(formatChanged),
            controlSize: nil
        )
        return SettingsFormSupport.popUpRow(L10n.tr("settings.save.defaultFormat"), popUp: formatPopUp)
    }

    private func buildQualityRow() -> NSStackView {
        let label = UIComponentFactory.label(L10n.tr("settings.save.quality"))
        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged)
        qualitySlider.translatesAutoresizingMaskIntoConstraints = false
        qualitySlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        qualityValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        return UIComponentFactory.row([label, qualitySlider, qualityValueLabel], spacing: 8)
    }

    private func buildTemplateSection() -> NSStackView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 6

        section.addArrangedSubview(UIComponentFactory.label(L10n.tr("settings.save.fileNameTemplate")))

        templateField.delegate = self
        templateField.translatesAutoresizingMaskIntoConstraints = false
        section.addArrangedSubview(templateField)

        previewLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        section.addArrangedSubview(previewLabel)

        SettingsFormSupport.addFullWidth(
            UIComponentFactory.noteLabel(L10n.tr("settings.save.templateNote")),
            to: section
        )
        return section
    }

    private func updateDirectoryUI() {
        if let path = currentDirectoryDisplayPath, !path.isEmpty {
            directoryLabel.stringValue = path
            directoryLabel.toolTip = path
            clearDirectoryButton.isEnabled = true
        } else {
            directoryLabel.stringValue = L10n.tr("settings.save.notConfigured")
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
