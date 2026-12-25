import Cocoa

@MainActor
final class SettingsSaveTabView: NSView, NSTextFieldDelegate {
    private let directoryLabel = NSTextField(labelWithString: L10n.tr("settings.save.notConfigured"))
    private let clearDirectoryButton = NSButton(title: L10n.tr("settings.save.clear"), target: nil, action: nil)
    private let formatPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let qualitySlider = NSSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let qualityValueLabel = NSTextField(labelWithString: "90%")
    private let templateField = NSTextField(string: SaveFileNameTemplate.defaultTemplate)
    private let previewLabel = NSTextField(labelWithString: "")
    private let dirNote = NSTextField(
        wrappingLabelWithString: L10n.tr("settings.save.quickSaveNote")
    )
    private let tokenNote = NSTextField(
        wrappingLabelWithString: L10n.tr("settings.save.templateNote")
    )
    private let autoSaveCheckbox = NSButton(
        checkboxWithTitle: L10n.tr("settings.save.autoSaveNote"),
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
            let idx = formatPopUp.indexOfSelectedItem
            let format = (idx >= 0 && idx < supportedFormats.count) ? supportedFormats[idx] : .png
            return SavePreferences(
                defaultFormat: format,
                compressionQuality: SavePreferences.clampedQuality(qualitySlider.doubleValue / 100),
                fileNameTemplate: templateField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? SaveFileNameTemplate.defaultTemplate
                    : templateField.stringValue,
                autoSaveEnabled: autoSaveCheckbox.state == .on,
                defaultDirectoryDisplayPath: currentDirectoryDisplayPath
            )
        }
        set {
            directoryChange = .unchanged
            currentDirectoryDisplayPath = newValue.defaultDirectoryDisplayPath
            updateDirectoryUI()
            let targetFormat = supportedFormats.contains(newValue.defaultFormat) ? newValue.defaultFormat : .png
            if let idx = supportedFormats.firstIndex(of: targetFormat) {
                formatPopUp.selectItem(at: idx)
            }
            let percent = (SavePreferences.clampedQuality(newValue.compressionQuality) * 100).rounded()
            qualitySlider.doubleValue = percent
            qualityValueLabel.stringValue = "\(Int(percent))%"
            templateField.stringValue = newValue.fileNameTemplate
            autoSaveCheckbox.state = newValue.autoSaveEnabled ? .on : .off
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
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(buildDirectoryRow())
        dirNote.font = .systemFont(ofSize: 11)
        dirNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(dirNote)

        stack.addArrangedSubview(buildFormatRow())
        stack.addArrangedSubview(buildQualityRow())
        stack.addArrangedSubview(buildTemplateSection())
        stack.addArrangedSubview(autoSaveCheckbox)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            dirNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            templateField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tokenNote.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func buildDirectoryRow() -> NSStackView {
        let label = NSTextField(labelWithString: L10n.tr("settings.save.defaultDirectory"))
        label.font = .systemFont(ofSize: 12, weight: .medium)

        directoryLabel.lineBreakMode = .byTruncatingMiddle
        directoryLabel.textColor = .secondaryLabelColor
        directoryLabel.translatesAutoresizingMaskIntoConstraints = false
        directoryLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 210).isActive = true

        let chooseButton = NSButton(
            title: L10n.tr("settings.save.chooseDirectory"),
            target: self,
            action: #selector(chooseDirectoryClicked)
        )
        chooseButton.bezelStyle = .rounded

        clearDirectoryButton.bezelStyle = .rounded
        clearDirectoryButton.target = self
        clearDirectoryButton.action = #selector(clearDirectoryClicked)

        let row = NSStackView(views: [label, directoryLabel, chooseButton, clearDirectoryButton])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func buildFormatRow() -> NSStackView {
        let label = NSTextField(labelWithString: L10n.tr("settings.save.defaultFormat"))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        for format in supportedFormats {
            formatPopUp.addItem(withTitle: format.displayTitle)
        }
        formatPopUp.target = self
        formatPopUp.action = #selector(formatChanged)
        let row = NSStackView(views: [label, formatPopUp])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func buildQualityRow() -> NSStackView {
        let label = NSTextField(labelWithString: L10n.tr("settings.save.quality"))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged)
        qualitySlider.translatesAutoresizingMaskIntoConstraints = false
        qualitySlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        qualityValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let row = NSStackView(views: [label, qualitySlider, qualityValueLabel])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func buildTemplateSection() -> NSStackView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 6

        let label = NSTextField(labelWithString: L10n.tr("settings.save.fileNameTemplate"))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        section.addArrangedSubview(label)

        templateField.delegate = self
        templateField.translatesAutoresizingMaskIntoConstraints = false
        section.addArrangedSubview(templateField)

        previewLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        previewLabel.textColor = .secondaryLabelColor
        section.addArrangedSubview(previewLabel)

        tokenNote.font = .systemFont(ofSize: 11)
        tokenNote.textColor = .secondaryLabelColor
        section.addArrangedSubview(tokenNote)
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
