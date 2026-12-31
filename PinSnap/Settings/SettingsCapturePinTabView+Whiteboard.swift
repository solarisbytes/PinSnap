import Cocoa

@MainActor
extension SettingsCapturePinTabView {
    func buildWhiteboardSection() -> NSStackView {
        let card = SettingsCardView()

        UIComponentFactory.configurePopup(
            whiteboardBgPopUp,
            options: WhiteboardBackgroundPreset.allCases.map { ($0.displayTitle, $0.rawValue) },
            target: self,
            action: #selector(whiteboardBackgroundChanged),
            controlSize: .regular
        )
        whiteboardBgPopUp.setAccessibilityLabel(L10n.tr("whiteboard.label.preset"))
        card.addRow(SettingsFormSupport.makeSettingRow(
            title: L10n.tr("whiteboard.label.preset"),
            trailing: whiteboardBgPopUp
        ))

        for field in [whiteboardWidthField, whiteboardHeightField] {
            field.alignment = .center
            field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 62).isActive = true
            field.delegate = self
            field.target = self
            field.action = #selector(whiteboardSizeCommitted)
        }
        whiteboardWidthField.setAccessibilityLabel(L10n.tr("settings.capturePin.whiteboardWidth"))
        whiteboardHeightField.setAccessibilityLabel(L10n.tr("settings.capturePin.whiteboardHeight"))
        whiteboardWidthField.setAccessibilityIdentifier("settings.whiteboardWidth")
        whiteboardHeightField.setAccessibilityIdentifier("settings.whiteboardHeight")

        let sizeControl = UIComponentFactory.row([
            whiteboardWidthField,
            UIComponentFactory.label("×", fontSize: 12, weight: .regular, color: .secondaryLabelColor),
            whiteboardHeightField,
            UIComponentFactory.label("px", fontSize: 12, weight: .regular, color: .secondaryLabelColor)
        ], spacing: 6)

        whiteboardSizeErrorLabel.font = .systemFont(ofSize: 11.5)
        whiteboardSizeErrorLabel.textColor = .systemRed
        whiteboardSizeErrorLabel.isHidden = true
        whiteboardSizeErrorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let titleLabel = NSTextField(labelWithString: L10n.tr("whiteboard.label.size"))
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        let textStack = NSStackView(views: [titleLabel, whiteboardSizeErrorLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        let sizeRow = SettingsFormSupport.makeRow(textContent: textStack, trailing: sizeControl)
        card.addRow(sizeRow)

        return SettingsFormSupport.makeSection(title: L10n.tr("settings.section.whiteboard"), card: card)
    }

    func commitPendingEdits() {
        commitWhiteboardIfValid()
    }

    func clearWhiteboardError() {
        whiteboardSizeErrorLabel.stringValue = ""
        whiteboardSizeErrorLabel.isHidden = true
        whiteboardWidthField.textColor = .labelColor
        whiteboardHeightField.textColor = .labelColor
    }

    @discardableResult
    private func validateWhiteboard(showError: Bool = true) -> Bool {
        let widthText = whiteboardWidthField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let heightText = whiteboardHeightField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let width = Int(widthText)
        let height = Int(heightText)
        let widthOK = width
            .map { (WhiteboardPreferences.minWidth ... WhiteboardPreferences.maxWidth).contains($0) } ?? false
        let heightOK = height
            .map { (WhiteboardPreferences.minHeight ... WhiteboardPreferences.maxHeight).contains($0) } ?? false
        whiteboardWidthField.textColor = widthOK ? .labelColor : .systemRed
        whiteboardHeightField.textColor = heightOK ? .labelColor : .systemRed
        guard showError else { return widthOK && heightOK }
        if widthOK, heightOK {
            whiteboardSizeErrorLabel.stringValue = ""
            whiteboardSizeErrorLabel.isHidden = true
        } else {
            if !widthOK, !heightOK {
                whiteboardSizeErrorLabel.stringValue = L10n.tr("settings.capturePin.whiteboardInvalidBoth")
            } else if !widthOK {
                whiteboardSizeErrorLabel.stringValue = L10n.tr("settings.capturePin.whiteboardInvalidWidth")
            } else {
                whiteboardSizeErrorLabel.stringValue = L10n.tr("settings.capturePin.whiteboardInvalidHeight")
            }
            whiteboardSizeErrorLabel.isHidden = false
        }
        return widthOK && heightOK
    }

    private func commitWhiteboardIfValid() {
        guard validateWhiteboard(), !isApplyingState else { return }
        let prefs = whiteboardPreferences
        lastValidWhiteboardPreferences = prefs
        onWhiteboardPreferencesChanged?(prefs)
    }

    @objc
    private func whiteboardBackgroundChanged() {
        guard !isApplyingState else { return }
        if validateWhiteboard() {
            commitWhiteboardIfValid()
        } else {
            let raw = whiteboardBgPopUp.selectedItem?.representedObject as? String
            let hex = raw ?? WhiteboardPreferences.defaultBackgroundHex
            onWhiteboardPreferencesChanged?(WhiteboardPreferences.normalized(
                backgroundColorHex: hex,
                width: lastValidWhiteboardPreferences.defaultWidth,
                height: lastValidWhiteboardPreferences.defaultHeight
            ))
        }
    }

    @objc
    private func whiteboardSizeCommitted() {
        commitWhiteboardIfValid()
    }

    func controlTextDidChange(_: Notification) {
        guard !isApplyingState else { return }
        validateWhiteboard()
    }

    func controlTextDidEndEditing(_: Notification) {
        guard !isApplyingState else { return }
        commitWhiteboardIfValid()
    }
}
