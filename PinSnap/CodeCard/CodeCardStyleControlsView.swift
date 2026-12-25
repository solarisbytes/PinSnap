import AppKit

@MainActor
final class CodeCardStyleControlsView: NSView {
    private let themePopup = NSPopUpButton()
    private let backgroundModePopup = NSPopUpButton()
    private let gradientPopup = NSPopUpButton()
    private let solidColorWell = NSColorWell()
    private let chromePopup = NSPopUpButton()
    private let trafficLightsCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    private let paddingPopup = NSPopUpButton()
    private let fontFamilyPopup = NSPopUpButton()
    private let fontSizePopup = NSPopUpButton()
    private let widthModePopup = NSPopUpButton()
    private let tabWidthPopup = NSPopUpButton()
    private let lineNumbersCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let scaleControl = NSSegmentedControl(
        labels: ["2x", "3x"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )

    private var currentStyle: CodeCardStyle = .default
    private var isSyncing = false

    var onStyleChanged: ((CodeCardStyle) -> Void)?

    // 测试可观测入口
    var fontPopup: NSPopUpButton { fontFamilyPopup }
    var colorWell: NSColorWell { solidColorWell }
    var paddingControl: NSPopUpButton { paddingPopup }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
        applyStyle(.default)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func applyStyle(_ style: CodeCardStyle) {
        isSyncing = true
        defer { isSyncing = false }
        currentStyle = style

        selectItem(in: themePopup, rawValue: style.themeID.rawValue)
        syncBackgroundControls(style.backgroundStyle)
        selectItem(in: chromePopup, rawValue: style.windowChromeStyle.rawValue)
        trafficLightsCheckbox.state = style.showTrafficLights ? .on : .off

        selectNearestPadding(style.padding)
        selectFontFamily(style.fontName)
        selectItem(in: fontSizePopup, rawValue: "\(Int(style.fontSize.rounded()))")
        selectItem(in: widthModePopup, rawValue: style.widthMode.rawValue)
        selectItem(in: tabWidthPopup, rawValue: "\(style.tabWidth)")
        lineNumbersCheckbox.state = style.showLineNumbers ? .on : .off
        scaleControl.selectedSegment = style.exportScale == .threeX ? 1 : 0
    }

    func selectBackgroundMode(index: Int) {
        backgroundModePopup.selectItem(at: index)
        backgroundModeChanged()
    }

    func cleanup() {
        solidColorWell.deactivate()
        if NSColorPanel.shared.isVisible {
            NSColorPanel.shared.orderOut(nil)
        }
    }

    private func syncBackgroundControls(_ bgStyle: CodeCardBackgroundStyle) {
        switch bgStyle {
        case let .gradient(preset):
            backgroundModePopup.selectItem(at: 0)
            gradientPopup.isHidden = false
            solidColorWell.deactivate()
            solidColorWell.isHidden = true
            selectItem(in: gradientPopup, rawValue: preset.rawValue)
        case let .solid(hex):
            backgroundModePopup.selectItem(at: 1)
            gradientPopup.isHidden = true
            solidColorWell.isHidden = false
            solidColorWell.color = ColorConversion.parseHex(hex)?.color.nsColor ?? .darkGray
        case .transparent:
            backgroundModePopup.selectItem(at: 2)
            gradientPopup.isHidden = true
            solidColorWell.deactivate()
            solidColorWell.isHidden = true
        }
    }

    private func buildUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55).cgColor
        layer?.cornerRadius = 8

        let stack = NSStackView(views: [buildThemeRow(), buildChromeRow(), buildTypographyRow()])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    private func buildThemeRow() -> NSStackView {
        configurePopup(themePopup, action: #selector(themeChanged))
        for id in CodeCardThemeID.allCases {
            themePopup.addItem(withTitle: id.displayName)
            themePopup.lastItem?.representedObject = id.rawValue
        }

        configurePopup(backgroundModePopup, action: #selector(backgroundModeChanged))
        backgroundModePopup.addItems(withTitles: [
            L10n.tr("codeCard.bg.gradient", fallback: "渐变"),
            L10n.tr("codeCard.bg.solid", fallback: "纯色"),
            L10n.tr("codeCard.bg.transparent", fallback: "透明")
        ])

        configurePopup(gradientPopup, action: #selector(gradientChanged))
        for preset in CodeCardGradientPreset.allCases {
            gradientPopup.addItem(withTitle: preset.displayName)
            gradientPopup.lastItem?.representedObject = preset.rawValue
        }

        solidColorWell.target = self
        solidColorWell.action = #selector(solidColorChanged)
        solidColorWell.widthAnchor.constraint(equalToConstant: 36).isActive = true
        solidColorWell.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let row = NSStackView(views: [
            makeLabel(L10n.tr("codeCard.style.theme", fallback: "主题")), themePopup,
            backgroundModePopup, gradientPopup, solidColorWell
        ])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    private func buildChromeRow() -> NSStackView {
        configurePopup(chromePopup, action: #selector(chromeChanged))
        for chrome in CodeCardWindowChromeStyle.allCases {
            chromePopup.addItem(withTitle: chrome.displayTitle)
            chromePopup.lastItem?.representedObject = chrome.rawValue
        }

        trafficLightsCheckbox.title = L10n.tr("codeCard.style.dots", fallback: "红黄绿点")
        trafficLightsCheckbox.controlSize = .small
        trafficLightsCheckbox.target = self
        trafficLightsCheckbox.action = #selector(trafficLightsChanged)

        configurePopup(paddingPopup, action: #selector(paddingChanged))
        for value in CodeCardStyle.paddingPresets {
            let intValue = Int(value)
            paddingPopup.addItem(withTitle: "\(intValue)pt")
            paddingPopup.lastItem?.representedObject = "\(intValue)"
        }

        configurePopup(widthModePopup, action: #selector(widthModeChanged))
        for mode in CodeCardWidthMode.allCases {
            widthModePopup.addItem(withTitle: mode.displayTitle)
            widthModePopup.lastItem?.representedObject = mode.rawValue
        }

        let row = NSStackView(views: [
            chromePopup, trafficLightsCheckbox,
            makeLabel(L10n.tr("codeCard.style.padding", fallback: "边距")), paddingPopup, widthModePopup
        ])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    private func buildTypographyRow() -> NSStackView {
        configurePopup(fontFamilyPopup, action: #selector(fontFamilyChanged))
        fontFamilyPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fontFamilyPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 100).isActive = true
        fontFamilyPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
        for name in CodeCardFontCatalog.availableMonospaceFontNames() {
            fontFamilyPopup.addItem(withTitle: name)
            fontFamilyPopup.lastItem?.representedObject = name
        }

        configurePopup(fontSizePopup, action: #selector(fontSizeChanged))
        for size in Int(CodeCardStyle.minFontSize) ... Int(CodeCardStyle.maxFontSize) {
            fontSizePopup.addItem(withTitle: "\(size)pt")
            fontSizePopup.lastItem?.representedObject = "\(size)"
        }

        configurePopup(tabWidthPopup, action: #selector(tabWidthChanged))
        for width in [2, 4] {
            tabWidthPopup.addItem(withTitle: "Tab \(width)")
            tabWidthPopup.lastItem?.representedObject = "\(width)"
        }

        lineNumbersCheckbox.title = L10n.tr("codeCard.style.lineNumbers", fallback: "行号")
        lineNumbersCheckbox.controlSize = .small
        lineNumbersCheckbox.target = self
        lineNumbersCheckbox.action = #selector(lineNumbersChanged)

        scaleControl.controlSize = .small
        scaleControl.target = self
        scaleControl.action = #selector(scaleChanged)

        let row = NSStackView(views: [
            fontFamilyPopup, fontSizePopup, tabWidthPopup, lineNumbersCheckbox, scaleControl
        ])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    private func configurePopup(_ popup: NSPopUpButton, action: Selector) {
        popup.controlSize = .small
        popup.target = self
        popup.action = action
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func selectItem(in popup: NSPopUpButton, rawValue: String) {
        if let item = popup.itemArray.first(where: { ($0.representedObject as? String) == rawValue }) {
            popup.select(item)
        }
    }

    private func selectNearestPadding(_ padding: CGFloat) {
        let nearest = CodeCardStyle.paddingPresets.min { abs($0 - padding) < abs($1 - padding) }
            ?? CodeCardStyle.defaultPadding
        selectItem(in: paddingPopup, rawValue: "\(Int(nearest.rounded()))")
    }

    private func selectFontFamily(_ fontName: String) {
        if let item = fontFamilyPopup.itemArray.first(where: { ($0.representedObject as? String) == fontName }) {
            fontFamilyPopup.select(item)
        } else if fontFamilyPopup.numberOfItems > 0 {
            fontFamilyPopup.selectItem(at: 0)
        }
    }

    private func emitStyle() {
        guard !isSyncing else { return }
        onStyleChanged?(currentStyle)
    }
}

extension CodeCardStyleControlsView {
    @objc
    private func themeChanged() {
        guard let raw = themePopup.selectedItem?.representedObject as? String,
              let id = CodeCardThemeID(rawValue: raw) else { return }
        currentStyle.themeID = id
        emitStyle()
    }

    @objc
    private func backgroundModeChanged() {
        switch backgroundModePopup.indexOfSelectedItem {
        case 1:
            let hex = currentStyle.backgroundStyle.normalizedSolidHex
            currentStyle.backgroundStyle = .solid(hex: hex)
            gradientPopup.isHidden = true
            solidColorWell.isHidden = false
            solidColorWell.color = ColorConversion.parseHex(hex)?.color.nsColor ?? .darkGray
        case 2:
            currentStyle.backgroundStyle = .transparent
            gradientPopup.isHidden = true
            solidColorWell.deactivate()
            solidColorWell.isHidden = true
        default:
            let preset = (gradientPopup.selectedItem?.representedObject as? String)
                .flatMap(CodeCardGradientPreset.init(rawValue:)) ?? .hyper
            currentStyle.backgroundStyle = .gradient(preset)
            gradientPopup.isHidden = false
            solidColorWell.deactivate()
            solidColorWell.isHidden = true
        }
        emitStyle()
    }

    @objc
    private func gradientChanged() {
        guard let raw = gradientPopup.selectedItem?.representedObject as? String,
              let preset = CodeCardGradientPreset(rawValue: raw) else { return }
        currentStyle.backgroundStyle = .gradient(preset)
        emitStyle()
    }

    @objc
    private func solidColorChanged() {
        guard !solidColorWell.isHidden else { return }
        let converted = solidColorWell.color.usingColorSpace(.sRGB) ?? solidColorWell.color
        let srgb = SRGBColor(
            red: converted.redComponent,
            green: converted.greenComponent,
            blue: converted.blueComponent,
            alpha: 1.0
        )
        currentStyle.backgroundStyle = .solid(hex: srgb.hexString)
        emitStyle()
    }

    @objc
    private func chromeChanged() {
        guard let raw = chromePopup.selectedItem?.representedObject as? String,
              let style = CodeCardWindowChromeStyle(rawValue: raw) else { return }
        currentStyle.windowChromeStyle = style
        emitStyle()
    }

    @objc
    private func trafficLightsChanged() {
        currentStyle.showTrafficLights = trafficLightsCheckbox.state == .on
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
    private func fontFamilyChanged() {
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
    private func widthModeChanged() {
        guard let raw = widthModePopup.selectedItem?.representedObject as? String,
              let mode = CodeCardWidthMode(rawValue: raw) else { return }
        currentStyle.widthMode = mode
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
    private func lineNumbersChanged() {
        currentStyle.showLineNumbers = lineNumbersCheckbox.state == .on
        emitStyle()
    }

    @objc
    private func scaleChanged() {
        currentStyle.exportScale = scaleControl.selectedSegment == 1 ? .threeX : .twoX
        emitStyle()
    }
}
