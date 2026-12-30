import AppKit

@MainActor
final class CodeCardMorePopoverController: NSViewController {
    static let customWidthItemTag = -100

    let fontFamilyPopup = NSPopUpButton()
    private let fontSizePopup = NSPopUpButton()
    let paddingPopup = NSPopUpButton()
    let cornerRadiusPopup = NSPopUpButton()
    let widthModePopup = NSPopUpButton()
    private let tabWidthPopup = NSPopUpButton()
    private let scaleControl = NSSegmentedControl(
        labels: ["2x", "3x"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    let trafficLightsSwitch = NSSwitch()
    let dimCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let hideDiffCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let clearAllButton = NSButton()
    private let metaLabel = UIComponentFactory.label(
        "",
        fontSize: 11,
        weight: .regular,
        color: .secondaryLabelColor,
        alignment: .center
    )

    private var currentStyle: CodeCardStyle = .default
    private var currentAnnotations = CodeLineAnnotations()
    private var isSyncing = false

    var onStyleChanged: ((CodeCardStyle) -> Void)?
    var onAnnotationAction: ((CodeGutterAction) -> Void)?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 296, height: 348))
        view = container

        let stack = NSStackView(views: [
            makeSectionTitle(L10n.tr("codeCard.more.appearance")),
            makeLabeledRow(L10n.tr("codeCard.more.font"), control: configureFontPopup()),
            makeLabeledRow(L10n.tr("codeCard.more.size"), control: configureFontSizePopup()),
            makeLabeledRow(L10n.tr("codeCard.style.padding"), control: configurePaddingPopup()),
            makeLabeledRow(L10n.tr("codeCard.style.cornerRadius"), control: configureCornerRadiusPopup()),
            makeLabeledRow(L10n.tr("codeCard.more.width"), control: configureWidthPopup()),
            makeLabeledRow(L10n.tr("codeCard.more.tab"), control: configureTabPopup()),
            makeLabeledRow(L10n.tr("codeCard.more.scale"), control: configureScaleControl()),
            makeLabeledRow(L10n.tr("codeCard.style.dots"), control: configureTrafficLightsSwitch()),
            makeSeparator(),
            makeSectionTitle(L10n.tr("codeCard.more.annotations")),
            makeAnnotationButtonsRow(),
            makeAnnotationTogglesRow(),
            makeHintLabel(L10n.tr("codeCard.more.annotationsHint")),
            makeSeparator(),
            configureMetaLabel()
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12)
        ])
        for arranged in stack.arrangedSubviews {
            arranged.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        apply(style: currentStyle, annotations: currentAnnotations)
    }

    func apply(style: CodeCardStyle, annotations: CodeLineAnnotations) {
        isSyncing = true
        defer { isSyncing = false }
        currentStyle = style
        currentAnnotations = annotations

        selectItem(in: fontFamilyPopup, rawValue: style.fontName, fallbackFirst: true)
        selectItem(in: fontSizePopup, rawValue: "\(Int(style.fontSize.rounded()))")
        let nearestPad = CodeCardStyle.paddingPresets.min { abs($0 - style.padding) < abs($1 - style.padding) }
            ?? CodeCardStyle.defaultPadding
        selectItem(in: paddingPopup, rawValue: "\(Int(nearestPad.rounded()))")
        let nearestRadius = CodeCardStyle.cornerRadiusPresets
            .min { abs($0 - style.cornerRadius) < abs($1 - style.cornerRadius) }
            ?? CodeCardStyle.defaultCornerRadius
        selectItem(in: cornerRadiusPopup, rawValue: "\(Int(nearestRadius.rounded()))")
        syncWidthPopup(widthMode: style.widthMode, customCardWidth: style.customCardWidth)
        selectItem(in: tabWidthPopup, rawValue: "\(style.tabWidth)")
        scaleControl.selectedSegment = style.exportScale == .threeX ? 1 : 0
        trafficLightsSwitch.state = style.showTrafficLights ? .on : .off

        dimCheckbox.state = annotations.dimUnfocusedLines ? .on : .off
        hideDiffCheckbox.state = annotations.hideDiffMarkers ? .on : .off
        hideDiffCheckbox.isEnabled = annotations.hasAnyDiffLines
        clearAllButton.isHidden = !annotations.hasAnyFocusOrDiffMarks
    }

    func updateMetaText(_ text: String) {
        metaLabel.stringValue = text
    }

    private func makeSectionTitle(_ text: String) -> NSTextField {
        UIComponentFactory.label(text, fontSize: 11, weight: .semibold, color: .secondaryLabelColor)
    }

    private func makeHintLabel(_ text: String) -> NSTextField {
        UIComponentFactory.noteLabel(text, fontSize: 11, color: .tertiaryLabelColor, wrapping: false)
    }

    private func makeSeparator() -> NSBox {
        UIComponentFactory.horizontalBoxSeparator()
    }

    private func makeLabeledRow(_ title: String, control: NSView) -> NSStackView {
        UIComponentFactory.labeledRow(title, control: control)
    }

    private func configureFontPopup() -> NSPopUpButton {
        let names = CodeCardFontCatalog.availableMonospaceFontNames()
        return UIComponentFactory.configurePopup(
            fontFamilyPopup,
            options: names.map { ($0, $0) },
            target: self,
            action: #selector(fontChanged),
            maxWidth: 165
        )
    }

    private func configureFontSizePopup() -> NSPopUpButton {
        let options = (Int(CodeCardStyle.minFontSize) ... Int(CodeCardStyle.maxFontSize)).map { ("\($0)pt", "\($0)") }
        return UIComponentFactory.configurePopup(
            fontSizePopup,
            options: options,
            target: self,
            action: #selector(fontSizeChanged)
        )
    }

    private func configurePaddingPopup() -> NSPopUpButton {
        let options = CodeCardStyle.paddingPresets.map { value -> (String, String) in
            let intVal = Int(value)
            return ("\(intVal)pt", "\(intVal)")
        }
        return UIComponentFactory.configurePopup(
            paddingPopup,
            options: options,
            target: self,
            action: #selector(paddingChanged)
        )
    }

    private func configureCornerRadiusPopup() -> NSPopUpButton {
        let options = CodeCardStyle.cornerRadiusPresets.map { value -> (String, String) in
            let intVal = Int(value)
            let title = intVal == 0 ? L10n.tr("codeCard.cornerRadius.none") : "\(intVal)pt"
            return (title, "\(intVal)")
        }
        return UIComponentFactory.configurePopup(
            cornerRadiusPopup,
            options: options,
            target: self,
            action: #selector(cornerRadiusChanged)
        )
    }

    private func configureWidthPopup() -> NSPopUpButton {
        UIComponentFactory.configurePopup(
            widthModePopup,
            options: CodeCardWidthMode.allCases.map { ($0.displayTitle, $0.rawValue) },
            target: self,
            action: #selector(widthChanged)
        )
    }

    private func configureTabPopup() -> NSPopUpButton {
        UIComponentFactory.configurePopup(
            tabWidthPopup,
            options: [2, 4].map { ("\($0)", "\($0)") },
            target: self,
            action: #selector(tabWidthChanged)
        )
    }

    private func configureScaleControl() -> NSSegmentedControl {
        scaleControl.controlSize = .small
        scaleControl.target = self
        scaleControl.action = #selector(scaleChanged)
        return scaleControl
    }

    private func configureTrafficLightsSwitch() -> NSSwitch {
        trafficLightsSwitch.controlSize = .mini
        trafficLightsSwitch.target = self
        trafficLightsSwitch.action = #selector(trafficLightsChanged)
        trafficLightsSwitch.setAccessibilityLabel(L10n.tr("codeCard.style.dots"))
        return trafficLightsSwitch
    }

    private func syncWidthPopup(widthMode: CodeCardWidthMode, customCardWidth: CGFloat?) {
        if let existing = widthModePopup.itemArray.first(where: { $0.tag == Self.customWidthItemTag }) {
            widthModePopup.menu?.removeItem(existing)
        }
        if let customCardWidth {
            let title = L10n.format("codeCard.width.custom", Int(customCardWidth.rounded()))
            widthModePopup.addItem(withTitle: title)
            if let item = widthModePopup.lastItem {
                item.tag = Self.customWidthItemTag
                widthModePopup.select(item)
            }
        } else {
            selectItem(in: widthModePopup, rawValue: widthMode.rawValue)
        }
    }

    private func makeAnnotationButtonsRow() -> NSStackView {
        let row = NSStackView(views: [
            makeActionButton(L10n.tr("codeCard.line.highlight"), #selector(highlightClicked)),
            makeActionButton(L10n.tr("codeCard.line.blur"), #selector(blurClicked)),
            makeActionButton(L10n.tr("codeCard.diff.add"), #selector(diffAddClicked)),
            makeActionButton(L10n.tr("codeCard.diff.remove"), #selector(diffRemoveClicked)),
            makeActionButton(L10n.tr("codeCard.line.clear"), #selector(clearClicked))
        ])
        row.orientation = .horizontal
        row.spacing = 4
        row.alignment = .centerY
        return row
    }

    private func makeAnnotationTogglesRow() -> NSStackView {
        dimCheckbox.title = L10n.tr("codeCard.line.dimOthers")
        dimCheckbox.controlSize = .small
        dimCheckbox.target = self
        dimCheckbox.action = #selector(dimToggled)

        hideDiffCheckbox.title = L10n.tr("codeCard.diff.hideMarkers")
        hideDiffCheckbox.controlSize = .small
        hideDiffCheckbox.target = self
        hideDiffCheckbox.action = #selector(hideDiffToggled)

        clearAllButton.title = L10n.tr("codeCard.line.clearAll")
        clearAllButton.bezelStyle = .inline
        clearAllButton.controlSize = .mini
        clearAllButton.target = self
        clearAllButton.action = #selector(clearAllClicked)

        let row = NSStackView(views: [dimCheckbox, hideDiffCheckbox, NSView(), clearAllButton])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        return row
    }

    private func configureMetaLabel() -> NSTextField {
        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        return metaLabel
    }

    private func makeActionButton(_ title: String, _ action: Selector) -> NSButton {
        UIComponentFactory.roundedSmallButton(title: title, target: self, action: action)
    }

    private func selectItem(in popup: NSPopUpButton, rawValue: String, fallbackFirst: Bool = false) {
        UIComponentFactory.selectPopupItem(popup, rawValue: rawValue, fallbackFirst: fallbackFirst)
    }

    private func emitStyle() {
        guard !isSyncing else { return }
        onStyleChanged?(currentStyle)
    }
}

extension CodeCardMorePopoverController {
    @objc
    private func fontChanged() {
        guard let raw = fontFamilyPopup.selectedItem?.representedObject as? String else { return }
        currentStyle.fontName = raw
        emitStyle()
    }

    @objc
    private func fontSizeChanged() {
        guard let raw = fontSizePopup.selectedItem?.representedObject as? String,
              let value = Double(raw) else { return }
        currentStyle.fontSize = CGFloat(value)
        emitStyle()
    }

    @objc
    private func paddingChanged() {
        guard let raw = paddingPopup.selectedItem?.representedObject as? String,
              let value = Double(raw) else { return }
        currentStyle.padding = CGFloat(value)
        emitStyle()
    }

    @objc
    private func cornerRadiusChanged() {
        guard let raw = cornerRadiusPopup.selectedItem?.representedObject as? String,
              let value = Double(raw) else { return }
        currentStyle.cornerRadius = CGFloat(value)
        emitStyle()
    }

    @objc
    private func widthChanged() {
        guard let raw = widthModePopup.selectedItem?.representedObject as? String,
              let mode = CodeCardWidthMode(rawValue: raw) else { return }
        currentStyle.widthMode = mode
        currentStyle.customCardWidth = nil
        syncWidthPopup(widthMode: mode, customCardWidth: nil)
        emitStyle()
    }

    @objc
    private func tabWidthChanged() {
        guard let raw = tabWidthPopup.selectedItem?.representedObject as? String,
              let value = Int(raw) else { return }
        currentStyle.tabWidth = value <= 2 ? 2 : 4
        emitStyle()
    }

    @objc
    private func scaleChanged() {
        currentStyle.exportScale = scaleControl.selectedSegment == 1 ? .threeX : .twoX
        emitStyle()
    }

    @objc
    private func trafficLightsChanged() {
        currentStyle.showTrafficLights = trafficLightsSwitch.state == .on
        emitStyle()
    }

    @objc
    private func highlightClicked() { onAnnotationAction?(.highlight) }
    @objc
    private func blurClicked() { onAnnotationAction?(.blur) }
    @objc
    private func diffAddClicked() { onAnnotationAction?(.diffAdded) }
    @objc
    private func diffRemoveClicked() { onAnnotationAction?(.diffRemoved) }
    @objc
    private func clearClicked() { onAnnotationAction?(.clear) }
    @objc
    private func clearAllClicked() { onAnnotationAction?(.clearAll) }
    @objc
    private func dimToggled() { onAnnotationAction?(.toggleDimOthers) }
    @objc
    private func hideDiffToggled() { onAnnotationAction?(.toggleHideDiffMarkers) }
}
