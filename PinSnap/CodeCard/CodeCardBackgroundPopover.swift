import AppKit

@MainActor
final class CodeCardBackgroundPopoverController: NSViewController {
    private let modeControl = NSSegmentedControl(
        labels: [
            L10n.tr("codeCard.bg.solid"),
            L10n.tr("codeCard.bg.transparent")
        ],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let solidRow = NSStackView()
    let solidColorWell = NSColorWell()

    private var currentStyle: CodeCardStyle = .default
    var lastSolidHex = CodeCardBackgroundStyle.defaultSolidHex
    private var isSyncing = false

    var onStyleChanged: ((CodeCardStyle) -> Void)?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 224, height: 88))
        view = container

        modeControl.controlSize = .small
        modeControl.target = self
        modeControl.action = #selector(modeChanged)

        buildSolidRow()

        let stack = NSStackView(views: [modeControl, solidRow])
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
        case let .solid(hex):
            lastSolidHex = ColorConversion.parseHex(hex)?.hex ?? CodeCardBackgroundStyle.defaultSolidHex
            modeControl.selectedSegment = 0
            solidRow.isHidden = false
            solidColorWell.color = ColorConversion.parseHex(hex)?.color.nsColor ?? .darkGray
        case .transparent:
            modeControl.selectedSegment = 1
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

    private func buildSolidRow() {
        let label = NSTextField(labelWithString: L10n.tr("codeCard.more.customColor"))
        label.font = .systemFont(ofSize: 12)
        label.textColor = .labelColor

        solidColorWell.target = self
        solidColorWell.action = #selector(solidColorChanged)
        solidColorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        solidColorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true

        solidRow.setViews([label, NSView(), solidColorWell], in: .leading)
        solidRow.orientation = .horizontal
        solidRow.alignment = .centerY
        solidRow.spacing = 8
        solidRow.widthAnchor.constraint(equalToConstant: 192).isActive = true
    }

    private func emitStyle() {
        guard !isSyncing else { return }
        onStyleChanged?(currentStyle)
    }

    @objc
    private func modeChanged() {
        switch modeControl.selectedSegment {
        case 0:
            let hex = currentStyle.backgroundStyle.isTransparent
                ? lastSolidHex
                : currentStyle.backgroundStyle.normalizedSolidHex
            currentStyle.backgroundStyle = .solid(hex: hex)
        default:
            currentStyle.backgroundStyle = .transparent
        }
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
