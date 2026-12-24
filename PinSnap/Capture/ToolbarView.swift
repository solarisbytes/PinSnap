import AppKit

/// 截图选区下方的紧凑浮动工具栏（空间不足时置于上方，始终 clamp 在当前屏幕内）。
@MainActor
final class ToolbarView: NSView {
    var selectedTool: AnnotationTool = .select {
        didSet { updateControlStates() }
    }

    /// 当处于 `.select` 且选中已有标注时，用于驱动样式选项栏显隐与高亮。
    var inspectedAnnotationTool: AnnotationTool? {
        didSet { updateControlStates() }
    }

    var selectedColor: SRGBColor = .red {
        didSet { updateControlStates() }
    }

    var selectedLineWidth: CGFloat = 4 {
        didSet { updateControlStates() }
    }

    var selectedFontSize: CGFloat = 18 {
        didSet { updateControlStates() }
    }

    var canUndo = false {
        didSet { undoButton.isEnabled = canUndo }
    }

    var canRedo = false {
        didSet { redoButton.isEnabled = canRedo }
    }

    var isExportStyleEnabled = false {
        didSet { updateExportStyleButton() }
    }

    var onSelectTool: ((AnnotationTool) -> Void)?
    var onSelectColor: ((SRGBColor) -> Void)?
    var onSelectLineWidth: ((CGFloat) -> Void)?
    var onSelectFontSize: ((CGFloat) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onOCR: (() -> Void)?
    var onBarcode: (() -> Void)?
    var onToggleExportStyle: (() -> Void)?
    var onSavePNG: (() -> Void)?
    var onPin: (() -> Void)?
    var onCancel: (() -> Void)?
    var onConfirmCopy: (() -> Void)?

    private let stackView = NSStackView()
    private let optionsStack = NSStackView()
    private var toolButtons: [AnnotationTool: NSButton] = [:]
    private var colorButtons: [(color: SRGBColor, button: NSButton)] = []
    private let undoButton = NSButton()
    private let redoButton = NSButton()
    private let exportStyleButton = NSButton()
    private let widthSegment = NSSegmentedControl()
    private let fontSegment = NSSegmentedControl()

    private let palette: [SRGBColor] = [.red, .orange, .yellow, .green, .blue, .white, .black]
    private let lineWidths: [CGFloat] = [2, 4, 7]
    private let fontSizes: [CGFloat] = [14, 18, 26]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        updateControlStates()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private struct ToolSpec {
        let tool: AnnotationTool
        let symbol: String
        let tooltip: String
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor(white: 0.14, alpha: 0.94).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 4
        root.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        setupToolRow(in: root)
        setupOptionsRow(in: root)
    }

    private func setupToolRow(in root: NSStackView) {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 2
        root.addArrangedSubview(stackView)

        let toolSpecs: [ToolSpec] = [
            .init(tool: .select, symbol: "cursorarrow", tooltip: "选择 / 移动选区"),
            .init(tool: .rectangle, symbol: "rectangle", tooltip: "矩形"),
            .init(tool: .ellipse, symbol: "circle", tooltip: "椭圆"),
            .init(tool: .arrow, symbol: "arrow.up.right", tooltip: "箭头"),
            .init(tool: .freehand, symbol: "pencil", tooltip: "画笔"),
            .init(tool: .text, symbol: "textformat", tooltip: "文字"),
            .init(tool: .stepCounter, symbol: "1.circle", tooltip: "序号标注"),
            .init(tool: .mosaic, symbol: "checkerboard.rectangle", tooltip: "马赛克"),
            .init(tool: .blur, symbol: "aqi.medium", tooltip: "高斯模糊")
        ]
        for spec in toolSpecs {
            let button = makeIconButton(symbol: spec.symbol, tooltip: spec.tooltip)
            button.tag = AnnotationTool.allCases.firstIndex(of: spec.tool) ?? 0
            button.target = self
            button.action = #selector(toolButtonClicked(_:))
            toolButtons[spec.tool] = button
            stackView.addArrangedSubview(button)
        }

        stackView.addArrangedSubview(makeSeparator())
        addActionButtons()
    }

    private func addActionButtons() {
        configureIconButton(undoButton, symbol: "arrow.uturn.backward", tooltip: "撤销 (⌘Z)")
        undoButton.target = self
        undoButton.action = #selector(undoClicked)
        undoButton.isEnabled = false
        stackView.addArrangedSubview(undoButton)

        configureIconButton(redoButton, symbol: "arrow.uturn.forward", tooltip: "重做 (⇧⌘Z)")
        redoButton.target = self
        redoButton.action = #selector(redoClicked)
        redoButton.isEnabled = false
        stackView.addArrangedSubview(redoButton)

        stackView.addArrangedSubview(makeSeparator())

        let ocrBtn = makeIconButton(symbol: "text.viewfinder", tooltip: "识别文字 (OCR)")
        ocrBtn.target = self
        ocrBtn.action = #selector(ocrClicked)
        stackView.addArrangedSubview(ocrBtn)

        let barcodeBtn = makeIconButton(symbol: "qrcode.viewfinder", tooltip: "识别二维码 / 条形码")
        barcodeBtn.target = self
        barcodeBtn.action = #selector(barcodeClicked)
        stackView.addArrangedSubview(barcodeBtn)

        configureIconButton(exportStyleButton, symbol: "square.on.square.dashed", tooltip: "导出样式：圆角与阴影")
        exportStyleButton.target = self
        exportStyleButton.action = #selector(exportStyleClicked)
        stackView.addArrangedSubview(exportStyleButton)

        let saveBtn = makeIconButton(symbol: "square.and.arrow.down", tooltip: "保存 PNG (⌘S)")
        saveBtn.target = self
        saveBtn.action = #selector(saveClicked)
        stackView.addArrangedSubview(saveBtn)

        let pinBtn = makeIconButton(symbol: "pin.fill", tooltip: "贴图 (F3)")
        pinBtn.target = self
        pinBtn.action = #selector(pinClicked)
        stackView.addArrangedSubview(pinBtn)

        let cancelBtn = makeIconButton(symbol: "xmark", tooltip: "取消 (Esc)")
        cancelBtn.target = self
        cancelBtn.action = #selector(cancelClicked)
        stackView.addArrangedSubview(cancelBtn)

        let doneBtn = makeIconButton(symbol: "checkmark", tooltip: "复制并完成 (Enter)")
        doneBtn.contentTintColor = .systemGreen
        doneBtn.target = self
        doneBtn.action = #selector(doneClicked)
        stackView.addArrangedSubview(doneBtn)
    }

    private func setupOptionsRow(in root: NSStackView) {
        optionsStack.orientation = .horizontal
        optionsStack.alignment = .centerY
        optionsStack.spacing = 6
        optionsStack.edgeInsets = NSEdgeInsets(top: 1, left: 2, bottom: 1, right: 2)
        root.addArrangedSubview(optionsStack)

        for (index, color) in palette.enumerated() {
            let button = NSButton(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
            button.title = ""
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 9
            button.layer?.backgroundColor = color.cgColor
            button.layer?.borderWidth = 1.5
            button.layer?.borderColor = NSColor(white: 1, alpha: 0.4).cgColor
            button.tag = index
            button.target = self
            button.action = #selector(colorButtonClicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 18),
                button.heightAnchor.constraint(equalToConstant: 18)
            ])
            colorButtons.append((color, button))
            optionsStack.addArrangedSubview(button)
        }

        widthSegment.segmentCount = 3
        widthSegment.setLabel("细", forSegment: 0)
        widthSegment.setLabel("中", forSegment: 1)
        widthSegment.setLabel("粗", forSegment: 2)
        widthSegment.controlSize = .small
        widthSegment.selectedSegment = 1
        widthSegment.target = self
        widthSegment.action = #selector(widthChanged(_:))
        optionsStack.addArrangedSubview(widthSegment)

        fontSegment.segmentCount = 3
        fontSegment.setLabel("小", forSegment: 0)
        fontSegment.setLabel("中", forSegment: 1)
        fontSegment.setLabel("大", forSegment: 2)
        fontSegment.controlSize = .small
        fontSegment.selectedSegment = 1
        fontSegment.target = self
        fontSegment.action = #selector(fontChanged(_:))
        optionsStack.addArrangedSubview(fontSegment)
    }

    private func makeIconButton(symbol: String, tooltip: String) -> NSButton {
        let button = NSButton()
        configureIconButton(button, symbol: symbol, tooltip: tooltip)
        return button
    }

    private func configureIconButton(_ button: NSButton, symbol: String, tooltip: String) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 28),
            button.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    private func makeSeparator() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 1),
            view.heightAnchor.constraint(equalToConstant: 18)
        ])
        return view
    }

    private func updateControlStates() {
        for (tool, button) in toolButtons {
            let active = (tool == selectedTool)
            button.layer?.backgroundColor = active
                ? NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
                : NSColor.clear.cgColor
        }

        let styleTool = (selectedTool == .select ? inspectedAnnotationTool : selectedTool) ?? selectedTool
        let showOptions = styleTool.usesColor || styleTool.usesLineWidth || styleTool.usesFontSize
        optionsStack.isHidden = !showOptions
        widthSegment.isHidden = !styleTool.usesLineWidth
        fontSegment.isHidden = !styleTool.usesFontSize

        for (color, button) in colorButtons {
            let active = (color == selectedColor)
            button.layer?.borderWidth = active ? 2.5 : 1
            button.layer?.borderColor = active
                ? NSColor.controlAccentColor.cgColor
                : NSColor(white: 1, alpha: 0.45).cgColor
        }
        if let index = lineWidths.firstIndex(where: { abs($0 - selectedLineWidth) < 0.5 }) {
            widthSegment.selectedSegment = index
        }
        if let index = fontSizes.firstIndex(where: { abs($0 - selectedFontSize) < 0.5 }) {
            fontSegment.selectedSegment = index
        }
        updateExportStyleButton()
        invalidateIntrinsicContentSize()
    }

    private func updateExportStyleButton() {
        exportStyleButton.layer?.backgroundColor = isExportStyleEnabled
            ? NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
            : NSColor.clear.cgColor
    }

    /// 优先放在选区下方；下方不足放上方；始终 clamp 在当前屏幕 bounds 内。
    static func preferredFrame(
        toolbarSize: CGSize,
        forSelection selection: CGRect,
        in bounds: CGRect,
        spacing: CGFloat = 8,
        margin: CGFloat = 6
    ) -> CGRect {
        var originY = selection.minY - spacing - toolbarSize.height
        if originY < bounds.minY + margin {
            originY = selection.maxY + spacing
        }
        if originY + toolbarSize.height > bounds.maxY - margin {
            originY = bounds.minY + margin
        }
        let originX = min(
            max(selection.maxX - toolbarSize.width, bounds.minX + margin),
            max(bounds.minX + margin, bounds.maxX - toolbarSize.width - margin)
        )
        return CGRect(origin: CGPoint(x: originX, y: originY), size: toolbarSize)
    }
}

extension ToolbarView {
    @objc
    private func toolButtonClicked(_ sender: NSButton) {
        let all = AnnotationTool.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        let tool = all[sender.tag]
        selectedTool = tool
        onSelectTool?(tool)
    }

    @objc
    private func colorButtonClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < palette.count else { return }
        let color = palette[sender.tag]
        selectedColor = color
        onSelectColor?(color)
    }

    @objc
    private func widthChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < lineWidths.count else { return }
        selectedLineWidth = lineWidths[idx]
        onSelectLineWidth?(lineWidths[idx])
    }

    @objc
    private func fontChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < fontSizes.count else { return }
        selectedFontSize = fontSizes[idx]
        onSelectFontSize?(fontSizes[idx])
    }

    @objc
    private func undoClicked() { onUndo?() }
    @objc
    private func redoClicked() { onRedo?() }
    @objc
    private func ocrClicked() { onOCR?() }
    @objc
    private func barcodeClicked() { onBarcode?() }
    @objc
    private func exportStyleClicked() {
        isExportStyleEnabled.toggle()
        onToggleExportStyle?()
    }

    @objc
    private func saveClicked() { onSavePNG?() }
    @objc
    private func pinClicked() { onPin?() }
    @objc
    private func cancelClicked() { onCancel?() }
    @objc
    private func doneClicked() { onConfirmCopy?() }
}
