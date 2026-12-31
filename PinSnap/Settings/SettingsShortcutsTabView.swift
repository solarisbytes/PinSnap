import Carbon.HIToolbox
import Cocoa
import UniformTypeIdentifiers

@MainActor
final class SettingsShortcutsTabView: NSView {
    private var recorders: [HotKeyAction: ShortcutRecorderButton] = [:]
    private var errorLabels: [HotKeyAction: NSTextField] = [:]
    private var clearButtons: [HotKeyAction: NSButton] = [:]
    let ignoredAppsCard = SettingsCardView()
    var ignoredApps: [String] = []
    private var isRecordingActive = false
    private var isApplyingState = false

    var onShortcutsChanged: (([HotKeyAction: HotKeyShortcut]) -> Void)?
    var onIgnoredBundleIDsChanged: (([String]) -> Void)?
    var onRecordingStateChanged: ((Bool) -> Void)?
    /// Test-injectable app chooser to avoid presenting a real NSOpenPanel.
    var appPicker: (() -> [URL])?

    init(shortcuts: [HotKeyAction: HotKeyShortcut]) {
        super.init(frame: .zero)
        for action in HotKeyAction.allCases {
            recorders[action] = ShortcutRecorderButton(shortcut: shortcuts[action])
        }
        buildUI()
        reload(shortcuts: shortcuts)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func reload(shortcuts: [HotKeyAction: HotKeyShortcut]) {
        isApplyingState = true
        defer { isApplyingState = false }
        cancelAllRecording()
        for action in HotKeyAction.allCases {
            recorders[action]?.shortcut = shortcuts[action]
            setError("", for: action)
            refreshRow(for: action)
        }
    }

    var ignoredBundleIDs: [String] {
        get { ignoredApps }
        set {
            ignoredApps = ShortcutStore.normalizeBundleIdentifiers(newValue)
            renderIgnoredApps()
        }
    }

    func currentShortcuts() -> [HotKeyAction: HotKeyShortcut] {
        var result: [HotKeyAction: HotKeyShortcut] = [:]
        for action in HotKeyAction.allCases {
            if let shortcut = recorders[action]?.shortcut {
                result[action] = shortcut
            }
        }
        return result
    }

    func cancelAllRecording() {
        for (_, recorder) in recorders {
            recorder.cancelRecording()
        }
        clearAllErrors()
        syncRecordingState()
    }

    private func buildUI() {
        let form = SettingsFormSupport.makeScrollableForm()
        SettingsFormSupport.installScrollableForm(form, in: self)
        let stack = form.stack

        let captureActions: [HotKeyAction] = [
            .capture,
            .delayedCapture,
            .captureLastRegionCopy,
            .captureLastRegionPin,
            .captureOCR,
            .recordScreen
        ]
        let pinActions: [HotKeyAction] = [
            .pin,
            .togglePinsVisibility,
            .restoreAllMouseEvents,
            .reopenLastClosedPin,
            .openWhiteboard,
            .openCodeCard
        ]
        SettingsFormSupport.addFullWidth(
            buildShortcutSection(
                title: L10n.tr("settings.section.capture"),
                actions: captureActions,
                showsRecordNote: true
            ),
            to: stack
        )
        SettingsFormSupport.addFullWidth(
            buildShortcutSection(
                title: L10n.tr("settings.section.pin"),
                actions: pinActions,
                showsRecordNote: false
            ),
            to: stack
        )
        SettingsFormSupport.addFullWidth(buildIgnoredAppsSection(), to: stack)
    }

    private func buildShortcutSection(
        title: String,
        actions: [HotKeyAction],
        showsRecordNote: Bool
    ) -> NSStackView {
        let card = SettingsCardView()
        for action in actions {
            guard let recorder = recorders[action] else { continue }
            let row = makeRow(for: action, recorder: recorder)
            card.addRow(row, insetVertical: 8)
        }
        let section = SettingsFormSupport.makeSection(title: title, card: card)
        if showsRecordNote {
            let note = SettingsFormSupport.makeSectionDescription(L10n.tr("settings.shortcuts.recordNote"))
            section.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
            section.setCustomSpacing(8, after: card)
        }
        return section
    }

    private func makeRow(for action: HotKeyAction, recorder: ShortcutRecorderButton) -> NSView {
        let errorLabel = NSTextField(wrappingLabelWithString: "")
        configureErrorLabel(errorLabel, for: action)
        let textStack = makeTextStack(title: action.title, errorLabel: errorLabel)
        let clearSlot = makeClearSlot(for: action)
        configureRecorder(recorder, for: action)
        let slot = UIComponentFactory.row([recorder, clearSlot], spacing: 6)
        return SettingsFormSupport.makeRow(textContent: textStack, trailing: slot)
    }

    private func configureErrorLabel(_ label: NSTextField, for action: HotKeyAction) {
        label.font = .systemFont(ofSize: 11.5)
        label.textColor = .systemRed
        label.isHidden = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        errorLabels[action] = label
    }

    private func makeTextStack(title: String, errorLabel: NSTextField) -> NSStackView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        let stack = NSStackView(views: [titleLabel, errorLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        return stack
    }

    private func makeClearSlot(for action: HotKeyAction) -> NSView {
        let clearButton = NSButton(frame: .zero)
        clearButton.isBordered = false
        clearButton.setButtonType(.momentaryChange)
        clearButton.imagePosition = .imageOnly
        clearButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        clearButton.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        clearButton.contentTintColor = .tertiaryLabelColor
        clearButton.target = self
        clearButton.action = #selector(clearShortcutClicked(_:))
        clearButton.tag = Int(action.carbonID)
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        let clearLabel = L10n.format("settings.shortcuts.clearAccessibility", action.title)
        clearButton.toolTip = clearLabel
        clearButton.setAccessibilityLabel(clearLabel)
        clearButtons[action] = clearButton
        let slot = NSView()
        slot.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(clearButton)
        NSLayoutConstraint.activate([
            slot.widthAnchor.constraint(equalToConstant: 20),
            slot.heightAnchor.constraint(equalToConstant: 20),
            clearButton.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            clearButton.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            clearButton.topAnchor.constraint(equalTo: slot.topAnchor),
            clearButton.bottomAnchor.constraint(equalTo: slot.bottomAnchor)
        ])
        return slot
    }

    private func configureRecorder(_ recorder: ShortcutRecorderButton, for action: HotKeyAction) {
        recorder.translatesAutoresizingMaskIntoConstraints = false
        recorder.widthAnchor.constraint(greaterThanOrEqualToConstant: 92).isActive = true
        recorder.allowsClear = action.defaultShortcut == nil
        recorder.actionTitle = action.title
        recorder.validateCandidate = { [weak self] candidate in
            guard let self else { return nil }
            var candidateMap = currentShortcuts()
            candidateMap[action] = candidate
            guard let conflict = ShortcutStore.findConflict(in: candidateMap) else { return nil }
            let other = conflict.0 == action ? conflict.1 : conflict.0
            return L10n.format("settings.shortcuts.conflictInline", other.title)
        }
        recorder.onValidationMessage = { [weak self] message in
            self?.setError(message, for: action)
        }
        recorder.onBeginRecording = { [weak self] active in
            guard let self else { return }
            for (_, other) in recorders where other !== active {
                other.cancelRecording()
            }
            clearAllErrors()
            syncRecordingState()
        }
        recorder.onEndRecording = { [weak self] in
            self?.syncRecordingState()
        }
        recorder.onShortcutChanged = { [weak self] in
            guard let self, !isApplyingState else { return }
            refreshRow(for: action)
            onShortcutsChanged?(currentShortcuts())
        }
    }

    private func refreshRow(for action: HotKeyAction) {
        guard let recorder = recorders[action] else { return }
        let shortcut = recorder.shortcut
        let current = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
        recorder.setAccessibilityLabel(L10n.format("settings.shortcuts.accessibility", action.title, current))
        if let clearButton = clearButtons[action] {
            let canClear = action.defaultShortcut == nil && shortcut != nil
            clearButton.isHidden = !canClear
            clearButton.isEnabled = canClear
        }
    }

    private func setError(_ message: String, for action: HotKeyAction) {
        guard let label = errorLabels[action] else { return }
        label.stringValue = message
        label.isHidden = message.isEmpty
    }

    private func clearAllErrors() {
        for action in HotKeyAction.allCases {
            setError("", for: action)
        }
    }

    private func syncRecordingState() {
        let nowActive = recorders.values.contains { $0.isRecording }
        guard nowActive != isRecordingActive else { return }
        isRecordingActive = nowActive
        onRecordingStateChanged?(nowActive)
    }

    @objc
    private func clearShortcutClicked(_ sender: NSButton) {
        guard let action = HotKeyAction.from(carbonID: UInt32(max(0, sender.tag))) else { return }
        recorders[action]?.clearShortcut()
    }
}
