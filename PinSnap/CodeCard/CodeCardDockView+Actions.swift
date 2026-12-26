import AppKit

extension CodeCardDockView {
    func makeLabeledControl(_ title: String, control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail

        let slot = NSView()
        slot.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(control)
        NSLayoutConstraint.activate([
            slot.heightAnchor.constraint(equalToConstant: 22),
            control.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            control.trailingAnchor.constraint(lessThanOrEqualTo: slot.trailingAnchor),
            control.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
        ])

        let column = NSStackView(views: [label, slot])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 4
        return column
    }

    func configureBackgroundControls() -> NSStackView {
        let toggle = configureMiniSwitch(
            backgroundSwitch,
            titleKey: "codeCard.dock.background",
            action: #selector(backgroundSwitchChanged)
        )

        bgSwatchButton.target = self
        bgSwatchButton.action = #selector(toggleBackgroundPopover)
        bgSwatchButton.toolTip = L10n.tr("codeCard.dock.background")
        bgSwatchButton.setAccessibilityLabel(L10n.tr("codeCard.dock.background"))

        let stack = NSStackView(views: [toggle, bgSwatchButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        return stack
    }

    func configureDarkModeSwitch() -> NSSwitch {
        configureMiniSwitch(
            darkModeSwitch,
            titleKey: "codeCard.dock.darkMode",
            action: #selector(darkModeSwitchChanged)
        )
    }

    func configureLineNumbersSwitch() -> NSSwitch {
        configureMiniSwitch(
            lineNumbersSwitch,
            titleKey: "codeCard.style.lineNumbers",
            action: #selector(lineNumbersSwitchChanged)
        )
    }

    private func configureMiniSwitch(_ control: NSSwitch, titleKey: String, action: Selector) -> NSSwitch {
        let title = L10n.tr(titleKey)
        control.controlSize = .mini
        control.target = self
        control.action = action
        control.toolTip = title
        control.setAccessibilityLabel(title)
        return control
    }

    func syncBackgroundControls(_ backgroundStyle: CodeCardBackgroundStyle) {
        if !backgroundStyle.isTransparent {
            lastNonTransparentBackgroundStyle = backgroundStyle
        }
        let isEnabled = !backgroundStyle.isTransparent
        backgroundSwitch.state = isEnabled ? .on : .off
        bgSwatchButton.backgroundStyle = backgroundStyle
        bgSwatchButton.alphaValue = isEnabled ? 1.0 : 0.45
    }

    func syncPaddingSegment(_ padding: CGFloat) {
        switch Int(padding.rounded()) {
        case 16: paddingControl.selectedSegment = 0
        case 32: paddingControl.selectedSegment = 1
        case 48: paddingControl.selectedSegment = 2
        case 64: paddingControl.selectedSegment = 3
        default: paddingControl.selectedSegment = -1
        }
    }

    func updateLanguagePopup(resolved: CodeLanguage) {
        if let autoItem = languagePopup.item(at: 0) {
            if resolved != .auto, resolved != .plainText {
                autoItem.title = "\(CodeLanguage.auto.displayName) (\(resolved.displayName))"
            } else {
                autoItem.title = CodeLanguage.auto.displayName
            }
        }
        selectItem(in: languagePopup, rawValue: selectedLanguage.rawValue)
    }

    func selectItem(in popup: NSPopUpButton, rawValue: String) {
        if let item = popup.itemArray.first(where: { ($0.representedObject as? String) == rawValue }) {
            popup.select(item)
        }
    }

    func emitStyle() {
        guard !isSyncing else { return }
        darkModeSwitch.state = currentStyle.windowChromeStyle.resolvedIsDark(for: currentStyle.theme) ? .on : .off
        backgroundPopoverController.applyStyle(currentStyle)
        morePopoverController.apply(style: currentStyle, annotations: currentAnnotations)
        onStyleChanged?(currentStyle)
    }

    @objc
    func themeChanged() {
        guard let raw = themePopup.selectedItem?.representedObject as? String,
              let id = CodeCardThemeID(rawValue: raw) else { return }
        currentStyle.themeID = id
        emitStyle()
    }

    @objc
    func toggleBackgroundPopover() {
        if backgroundPopover.isShown {
            backgroundPopover.performClose(nil)
        } else {
            if morePopover.isShown { morePopover.performClose(nil) }
            backgroundPopoverController.applyStyle(currentStyle)
            // NSButton is flipped (isFlipped == true), so .minY anchors the popover above the dock.
            backgroundPopover.show(relativeTo: bgSwatchButton.bounds, of: bgSwatchButton, preferredEdge: .minY)
        }
    }

    @objc
    func backgroundSwitchChanged() {
        if backgroundSwitch.state == .on {
            currentStyle.backgroundStyle = lastNonTransparentBackgroundStyle
        } else {
            if !currentStyle.backgroundStyle.isTransparent {
                lastNonTransparentBackgroundStyle = currentStyle.backgroundStyle
            }
            currentStyle.backgroundStyle = .transparent
        }
        syncBackgroundControls(currentStyle.backgroundStyle)
        emitStyle()
    }

    @objc
    func darkModeSwitchChanged() {
        currentStyle.windowChromeStyle = darkModeSwitch.state == .on ? .dark : .light
        emitStyle()
    }

    @objc
    func lineNumbersSwitchChanged() {
        currentStyle.showLineNumbers = lineNumbersSwitch.state == .on
        emitStyle()
    }

    @objc
    func paddingSegmentChanged() {
        let values: [CGFloat] = [16, 32, 48, 64]
        let idx = paddingControl.selectedSegment
        guard values.indices.contains(idx) else { return }
        currentStyle.padding = values[idx]
        emitStyle()
    }

    @objc
    func languageChanged() {
        guard let raw = languagePopup.selectedItem?.representedObject as? String,
              let lang = CodeLanguage(rawValue: raw) else { return }
        selectedLanguage = lang
        onLanguageChanged?(lang)
    }

    @objc
    func toggleMorePopover() {
        if morePopover.isShown {
            morePopover.performClose(nil)
        } else {
            if backgroundPopover.isShown { backgroundPopover.performClose(nil) }
            morePopoverController.apply(style: currentStyle, annotations: currentAnnotations)
            morePopover.show(relativeTo: moreButton.bounds, of: moreButton, preferredEdge: .minY)
        }
    }

    @objc
    func pinClicked() { onPinImage?() }
    @objc
    func copyClicked() { onCopyImage?() }
    @objc
    private func saveClicked() { onSaveImage?() }
    @objc
    private func quickSaveClicked() { onQuickSaveImage?() }

    @objc
    func showExportMenu() {
        let menu = NSMenu()
        menu.addItem(makeExportItem(L10n.tr("codeCard.action.copy"), #selector(copyClicked)))
        menu.addItem(makeExportItem(L10n.tr("codeCard.action.pin"), #selector(pinClicked)))
        menu.addItem(.separator())
        menu.addItem(makeExportItem(L10n.tr("codeCard.action.save"), #selector(saveClicked)))
        menu.addItem(makeExportItem(L10n.tr("codeCard.action.quickSave"), #selector(quickSaveClicked)))
        menu.update()
        let menuSize = menu.size
        let point = NSPoint(
            x: exportMenuButton.bounds.maxX - menuSize.width,
            y: -menuSize.height - 6
        )
        menu.popUp(positioning: nil, at: point, in: exportMenuButton)
    }

    private func makeExportItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }
}

@MainActor
final class CodeCardMiniBackgroundButton: NSButton {
    var backgroundStyle: CodeCardBackgroundStyle = .gradient(.hyper) {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        title = ""
        isBordered = false
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func draw(_: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let path = NSBezierPath(ovalIn: rect)
        switch backgroundStyle {
        case let .gradient(preset):
            if let context = NSGraphicsContext.current?.cgContext {
                context.saveGState()
                path.addClip()
                preset.drawLinearGradient(in: rect, context: context)
                context.restoreGState()
            }
        case let .solid(hex):
            (ColorConversion.parseHex(hex)?.color.nsColor ?? .darkGray).setFill()
            path.fill()
        case .transparent:
            drawTransparentMiniGrid(in: rect, path: path)
        }
        path.lineWidth = 1.25
        NSColor.labelColor.withAlphaComponent(0.22).setStroke()
        path.stroke()
    }

    private func drawTransparentMiniGrid(in rect: NSRect, path: NSBezierPath) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        path.addClip()
        let cell: CGFloat = 5
        for row in 0 ..< 4 {
            for col in 0 ..< 4 {
                let color = (row + col).isMultiple(of: 2)
                    ? NSColor(white: 0.94, alpha: 1)
                    : NSColor(white: 0.72, alpha: 1)
                color.setFill()
                NSRect(
                    x: rect.minX + CGFloat(col) * cell,
                    y: rect.minY + CGFloat(row) * cell,
                    width: cell,
                    height: cell
                ).fill()
            }
        }
        context.restoreGState()
    }
}
