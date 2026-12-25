import Cocoa

@MainActor
final class SettingsCapturePinTabView: NSView {
    private let delayField = NSTextField(string: "3")
    private let delayStepper = NSStepper()
    private let defaultShadowCheckbox = NSButton(
        checkboxWithTitle: "新贴图默认启用窗口投影（已含导出阴影的贴图自动避免双层阴影）",
        target: nil,
        action: nil
    )
    private let ignoredTextView = NSTextView()

    var delayedCaptureSeconds: Int {
        get {
            let value = Int(delayField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 3
            return min(max(value, 1), 15)
        }
        set {
            let clamped = min(max(newValue, 1), 15)
            delayField.stringValue = "\(clamped)"
            delayStepper.integerValue = clamped
        }
    }

    var defaultPinShadowEnabled: Bool {
        get { defaultShadowCheckbox.state == .on }
        set { defaultShadowCheckbox.state = newValue ? .on : .off }
    }

    var ignoredBundleIDs: [String] {
        get {
            let lines = ignoredTextView.string.components(separatedBy: .newlines)
            return ShortcutStore.normalizeBundleIdentifiers(lines)
        }
        set {
            ignoredTextView.string = newValue.joined(separator: "\n")
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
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

        stack.addArrangedSubview(buildDelayRow())
        let delayNote = NSTextField(
            wrappingLabelWithString: "延时截图倒计时期间按 Esc 或点击菜单可随时取消；截屏时自动排除倒计时浮层。"
        )
        delayNote.font = .systemFont(ofSize: 11)
        delayNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(delayNote)

        stack.addArrangedSubview(defaultShadowCheckbox)

        let ignoreTitle = NSTextField(labelWithString: "忽略热键的应用 Bundle ID（每行一个）：")
        ignoreTitle.font = .systemFont(ofSize: 12, weight: .medium)
        stack.addArrangedSubview(ignoreTitle)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        ignoredTextView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        ignoredTextView.isRichText = false
        ignoredTextView.isAutomaticDashSubstitutionEnabled = false
        ignoredTextView.isAutomaticQuoteSubstitutionEnabled = false
        ignoredTextView.isAutomaticSpellingCorrectionEnabled = false
        ignoredTextView.isAutomaticTextReplacementEnabled = false
        scrollView.documentView = ignoredTextView
        stack.addArrangedSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.heightAnchor.constraint(equalToConstant: 140)
        ])

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            delayNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func buildDelayRow() -> NSStackView {
        let label = NSTextField(labelWithString: "默认延时截图秒数：")
        label.font = .systemFont(ofSize: 12, weight: .medium)

        delayField.alignment = .center
        delayField.translatesAutoresizingMaskIntoConstraints = false
        delayField.widthAnchor.constraint(equalToConstant: 48).isActive = true
        delayField.target = self
        delayField.action = #selector(delayFieldChanged)

        delayStepper.minValue = 1
        delayStepper.maxValue = 15
        delayStepper.increment = 1
        delayStepper.integerValue = 3
        delayStepper.target = self
        delayStepper.action = #selector(delayStepperChanged)

        let preset3 = makePresetButton(title: "3 秒", tag: 3)
        let preset5 = makePresetButton(title: "5 秒", tag: 5)
        let unitLabel = NSTextField(labelWithString: "秒（1–15）")
        unitLabel.font = .systemFont(ofSize: 11)
        unitLabel.textColor = .secondaryLabelColor

        let row = NSStackView(views: [label, delayField, delayStepper, preset3, preset5, unitLabel])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func makePresetButton(title: String, tag: Int) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(delayPresetClicked(_:)))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.tag = tag
        return button
    }

    @objc
    private func delayFieldChanged() {
        delayedCaptureSeconds = delayedCaptureSeconds
    }

    @objc
    private func delayStepperChanged() {
        delayedCaptureSeconds = delayStepper.integerValue
    }

    @objc
    private func delayPresetClicked(_ sender: NSButton) {
        delayedCaptureSeconds = sender.tag
    }
}
