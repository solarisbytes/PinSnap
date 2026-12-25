import Cocoa

@MainActor
final class SettingsSaveTabView: NSView, NSTextFieldDelegate {
    private let directoryLabel = NSTextField(labelWithString: "未配置")
    private let clearDirectoryButton = NSButton(title: "清除", target: nil, action: nil)
    private let formatPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let qualitySlider = NSSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let qualityValueLabel = NSTextField(labelWithString: "90%")
    private let templateField = NSTextField(string: SaveFileNameTemplate.defaultTemplate)
    private let previewLabel = NSTextField(labelWithString: "")
    private let dirNote = NSTextField(
        wrappingLabelWithString: "通过系统“选择文件夹”显式授权后，可使用快捷键 ⌥⌘S 或贴图右键“快捷保存”无弹窗写入。"
    )
    private let tokenNote = NSTextField(
        wrappingLabelWithString: "可用占位符：{yyyy} {MM} {dd} {HH} {mm} {ss} {counter}（自动净化非法字符与路径分隔符）"
    )
    private let autoSaveCheckbox = NSButton(
        checkboxWithTitle: "复制或贴图时自动保存到默认目录（默认关闭；按住 ⌥ 可单次跳过）",
        target: nil,
        action: nil
    )

    private let supportedFormats: [ImageExportFormat]
    private var currentDirectoryDisplayPath: String?
    private(set) var directoryChange: SaveDirectoryChange = .unchanged
    var onStatusMessage: ((String) -> Void)?

    /// 测试可注入目录选择回调，避免弹出真实 NSOpenPanel。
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
        let label = NSTextField(labelWithString: "默认保存目录：")
        label.font = .systemFont(ofSize: 12, weight: .medium)

        directoryLabel.lineBreakMode = .byTruncatingMiddle
        directoryLabel.textColor = .secondaryLabelColor
        directoryLabel.translatesAutoresizingMaskIntoConstraints = false
        directoryLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 210).isActive = true

        let chooseButton = NSButton(title: "选择目录…", target: self, action: #selector(chooseDirectoryClicked))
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
        let label = NSTextField(labelWithString: "默认导出格式：")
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
        let label = NSTextField(labelWithString: "有损压缩质量：")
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

        let label = NSTextField(labelWithString: "文件命名模板：")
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
            directoryLabel.stringValue = "未配置"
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
        previewLabel.stringValue = "预览：\(sampleName)"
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
            panel.prompt = "授权此目录"
            panel.title = "选择默认保存目录"
            chosenURL = panel.runModal() == .OK ? panel.url : nil
        }
        guard let chosenURL else { return }
        guard chosenURL.isFileURL else {
            onStatusMessage?("请选择有效的本地目录")
            return
        }
        directoryChange = .set(chosenURL)
        currentDirectoryDisplayPath = chosenURL.path
        updateDirectoryUI()
        onStatusMessage?("目录将在点击“保存”后完成授权")
    }

    @objc
    private func clearDirectoryClicked() {
        directoryChange = .clear
        currentDirectoryDisplayPath = nil
        updateDirectoryUI()
        onStatusMessage?("默认保存目录将在点击“保存”后清除")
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
