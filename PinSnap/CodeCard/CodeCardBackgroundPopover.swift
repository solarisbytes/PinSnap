import AppKit

@MainActor
final class CodeCardBackgroundPopoverController: NSViewController {
    private let modeControl = NSSegmentedControl(
        labels: [
            L10n.tr("codeCard.bg.gradient"),
            L10n.tr("codeCard.bg.solid"),
            L10n.tr("codeCard.bg.transparent")
        ],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let gradientGrid = NSStackView()
    private let solidRow = UIComponentFactory.row([])
    let solidColorWell = NSColorWell()
    private var swatchButtons: [CodeCardGradientPreset: CodeCardSwatchButton] = [:]

    private var currentStyle: CodeCardStyle = .default
    var lastGradientPreset: CodeCardGradientPreset = .hyper
    var lastSolidHex = CodeCardBackgroundStyle.defaultSolidHex
    private var isSyncing = false

    var onStyleChanged: ((CodeCardStyle) -> Void)?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 224, height: 122))
        view = container

        modeControl.controlSize = .small
        modeControl.target = self
        modeControl.action = #selector(modeChanged)

        buildGradientGrid()
        buildSolidRow()

        let stack = NSStackView(views: [modeControl, gradientGrid, solidRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -12),
            modeControl.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        applyStyle(currentStyle)
    }

    func applyStyle(_ style: CodeCardStyle) {
        isSyncing = true
        defer { isSyncing = false }
        currentStyle = style

        switch style.backgroundStyle {
        case let .gradient(preset):
            lastGradientPreset = preset
            modeControl.selectedSegment = 0
            gradientGrid.isHidden = false
            solidRow.isHidden = true
            solidColorWell.deactivate()
            for (item, button) in swatchButtons {
                button.isSelectedSwatch = (item == preset)
            }
        case let .solid(hex):
            lastSolidHex = ColorConversion.parseHex(hex)?.hex ?? CodeCardBackgroundStyle.defaultSolidHex
            modeControl.selectedSegment = 1
            gradientGrid.isHidden = true
            solidRow.isHidden = false
            solidColorWell.color = ColorConversion.parseHex(hex)?.color.nsColor ?? .darkGray
        case .transparent:
            modeControl.selectedSegment = 2
            gradientGrid.isHidden = true
            solidRow.isHidden = true
            solidColorWell.deactivate()
        }
    }

    func selectBackgroundMode(index: Int) {
        modeControl.selectedSegment = index
        modeChanged()
    }

    func cleanup() {
        solidColorWell.deactivate()
        SharedColorPanelCoordinator.shared.closeUnownedPanel()
    }

    private func buildGradientGrid() {
        let presets = CodeCardGradientPreset.allCases
        let row1 = NSStackView()
        let row2 = NSStackView()
        for row in [row1, row2] {
            row.orientation = .horizontal
            row.spacing = 8
            row.alignment = .centerY
        }
        for (index, preset) in presets.enumerated() {
            let button = CodeCardSwatchButton(preset: preset)
            button.target = self
            button.action = #selector(gradientSwatchClicked(_:))
            button.toolTip = preset.displayName
            swatchButtons[preset] = button
            (index < 4 ? row1 : row2).addArrangedSubview(button)
        }
        gradientGrid.setViews([row1, row2], in: .leading)
        gradientGrid.orientation = .vertical
        gradientGrid.spacing = 8
        gradientGrid.alignment = .centerX
    }

    private func buildSolidRow() {
        let label = UIComponentFactory.label(
            L10n.tr("codeCard.more.customColor"),
            fontSize: 12,
            weight: .regular
        )

        solidColorWell.target = self
        solidColorWell.action = #selector(solidColorChanged)
        solidColorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        solidColorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true

        solidRow.setViews([label, NSView(), solidColorWell], in: .leading)
        solidRow.widthAnchor.constraint(equalToConstant: 192).isActive = true
    }

    private func emitStyle() {
        guard !isSyncing else { return }
        onStyleChanged?(currentStyle)
    }

    @objc
    private func modeChanged() {
        switch modeControl.selectedSegment {
        case 1:
            currentStyle.backgroundStyle = .solid(hex: resolvedSolidHex)
        case 2:
            currentStyle.backgroundStyle = .transparent
        default:
            currentStyle.backgroundStyle = .gradient(resolvedGradientPreset)
        }
        applyStyle(currentStyle)
        emitStyle()
    }

    private var resolvedSolidHex: String {
        if case let .solid(hex) = currentStyle.backgroundStyle {
            return ColorConversion.parseHex(hex)?.hex ?? lastSolidHex
        }
        return lastSolidHex
    }

    private var resolvedGradientPreset: CodeCardGradientPreset {
        if case let .gradient(preset) = currentStyle.backgroundStyle {
            return preset
        }
        return lastGradientPreset
    }

    @objc
    private func gradientSwatchClicked(_ sender: CodeCardSwatchButton) {
        currentStyle.backgroundStyle = .gradient(sender.preset)
        applyStyle(currentStyle)
        emitStyle()
    }

    @objc
    private func solidColorChanged() {
        guard !solidRow.isHidden else { return }
        let converted = solidColorWell.color.usingColorSpace(.sRGB) ?? solidColorWell.color
        let srgb = SRGBColor(
            red: converted.redComponent,
            green: converted.greenComponent,
            blue: converted.blueComponent,
            alpha: 1.0
        )
        currentStyle.backgroundStyle = .solid(hex: srgb.hexString)
        lastSolidHex = srgb.hexString
        emitStyle()
    }
}

@MainActor
final class CodeCardSwatchButton: NSButton {
    let preset: CodeCardGradientPreset
    var isSelectedSwatch = false {
        didSet { needsDisplay = true }
    }

    init(preset: CodeCardGradientPreset) {
        self.preset = preset
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        title = ""
        isBordered = false
        widthAnchor.constraint(equalToConstant: 32).isActive = true
        heightAnchor.constraint(equalToConstant: 32).isActive = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func draw(_: NSRect) {
        let circleRect = bounds.insetBy(dx: 3, dy: 3)
        let path = NSBezierPath(ovalIn: circleRect)
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            path.addClip()
            preset.drawLinearGradient(in: circleRect, context: context)
            context.restoreGState()
        }

        if isSelectedSwatch {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        } else {
            path.lineWidth = 1
            NSColor.labelColor.withAlphaComponent(0.14).setStroke()
            path.stroke()
        }
    }
}
