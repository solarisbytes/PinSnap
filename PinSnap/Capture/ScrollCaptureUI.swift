import AppKit

/// Pass-through indicator frame around the target region during scroll capture; does not intercept underlying scroll
/// events.
@MainActor
final class ScrollCaptureBorderWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let borderView = ScrollBorderView()
    private static let borderOutset: CGFloat = 2

    convenience init(regionGlobalRect: CGRect) {
        let frame = regionGlobalRect.insetBy(dx: -Self.borderOutset, dy: -Self.borderOutset)
        self.init(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        FloatingWindowSupport.applyOverlayChrome(
            to: self,
            hasShadow: false,
            ignoresMouseEvents: true
        )
        animationBehavior = .none
        contentView = borderView
    }

    func setStatusColor(_ color: NSColor) {
        borderView.strokeColor = color
    }
}

@MainActor
private final class ScrollBorderView: NSView {
    var strokeColor: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        strokeColor.setStroke()
        path.stroke()
    }
}

/// Floating live preview and control panel for scroll capture (shown beside the selection and automatically clamped
/// within the visible screen area).
@MainActor
final class ScrollPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onCopy: (() -> Void)?
    var onPin: (() -> Void)?
    var onSavePNG: (() -> Void)?
    var onDone: (() -> Void)?
    var onContinue: (() -> Void)?
    var onPermissionRecheck: (() -> Void)?
    var onCancel: (() -> Void)?

    private let imageView = NSImageView()
    private let dimensionsLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: L10n.tr("scroll.status.initial"))
    private let continueButton = NSButton()
    private let doneButton = NSButton()
    private let permissionButton = NSButton()
    private let copyButton = NSButton()
    private let pinButton = NSButton()
    private let saveButton = NSButton()
    private let cancelButton = NSButton()

    private static let panelWidth: CGFloat = 240
    private static let panelHeight: CGFloat = 396

    convenience init(anchorRect: CGRect, screenVisibleFrame: CGRect) {
        let size = CGSize(width: Self.panelWidth, height: Self.panelHeight)
        let frame = Self.preferredFrame(
            panelSize: size,
            beside: anchorRect,
            in: screenVisibleFrame
        )
        self.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        FloatingWindowSupport.applyOverlayChrome(to: self, hasShadow: true)
        animationBehavior = .none
        isMovableByWindowBackground = true
        setupContent()
    }

    static func preferredFrame(
        panelSize: CGSize,
        beside anchorRect: CGRect,
        in visibleFrame: CGRect,
        spacing: CGFloat = 12,
        margin: CGFloat = 8
    ) -> CGRect {
        FloatingPlacement.frameBesideRightOrLeft(
            size: panelSize,
            anchor: anchorRect,
            in: visibleFrame,
            gap: spacing,
            margin: margin
        )
    }

    func updatePreview(
        thumbnail: CGImage?,
        width: Int,
        height: Int,
        status: String,
        isWarning: Bool = false
    ) {
        if let thumbnail {
            imageView.image = NSImage(
                cgImage: thumbnail,
                size: NSSize(width: thumbnail.width, height: thumbnail.height)
            )
        }
        dimensionsLabel.stringValue = "\(width) × \(height) px"
        statusLabel.stringValue = status
        statusLabel.textColor = isWarning ? .systemOrange : .secondaryLabelColor
    }

    func setExportEnabled(_ enabled: Bool) {
        copyButton.isEnabled = enabled
        pinButton.isEnabled = enabled
        saveButton.isEnabled = enabled
    }

    func setDoneEnabled(_ enabled: Bool) {
        doneButton.isEnabled = enabled
        doneButton.isHidden = !enabled
    }

    func setContinueVisible(_ visible: Bool) {
        continueButton.isHidden = !visible
    }

    func setPermissionRecheckVisible(_ visible: Bool) {
        permissionButton.isHidden = !visible
    }

    var areExportActionsEnabled: Bool {
        copyButton.isEnabled && pinButton.isEnabled && saveButton.isEnabled
    }

    var isDoneActionEnabled: Bool {
        !doneButton.isHidden && doneButton.isEnabled
    }

    var isContinueVisible: Bool {
        !continueButton.isHidden
    }

    var isPermissionRecheckVisible: Bool {
        !permissionButton.isHidden
    }

    var statusText: String {
        statusLabel.stringValue
    }

    private func setupContent() {
        let container = NSVisualEffectView()
        HUDCardStyle.apply(
            to: container,
            blendingMode: .behindWindow,
            cornerRadius: 10,
            borderColor: NSColor(white: 1, alpha: 0.18)
        )
        contentView = container

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        root.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let header = NSTextField(labelWithString: L10n.tr("scroll.panel.title"))
        header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.textColor = .white
        root.addArrangedSubview(header)

        setupPreviewArea(in: root)
        setupStatusLabels(in: root)
        setupActionButtons(in: root)
    }

    private func setupPreviewArea(in root: NSStackView) {
        let previewContainer = NSView()
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 6
        previewContainer.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.85).cgColor
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignBottom
        imageView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(imageView)
        NSLayoutConstraint.activate([
            previewContainer.widthAnchor.constraint(equalToConstant: Self.panelWidth - 20),
            previewContainer.heightAnchor.constraint(equalToConstant: 210),
            imageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 4),
            imageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -4),
            imageView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 4),
            imageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -4)
        ])
        root.addArrangedSubview(previewContainer)
    }

    private func setupStatusLabels(in root: NSStackView) {
        dimensionsLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        dimensionsLabel.textColor = .white
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        statusLabel.cell?.wraps = true
        statusLabel.widthAnchor.constraint(equalToConstant: Self.panelWidth - 20).isActive = true
        root.addArrangedSubview(dimensionsLabel)
        root.addArrangedSubview(statusLabel)
    }

    private func setupActionButtons(in root: NSStackView) {
        let row = makeButtonRow()
        configureButton(
            saveButton,
            title: L10n.tr("scroll.panel.save"),
            tooltip: L10n.tr("scroll.panel.save.tooltip"),
            action: #selector(saveClicked)
        )
        configureButton(
            pinButton,
            title: L10n.tr("scroll.panel.pin"),
            tooltip: L10n.tr("scroll.panel.pin.tooltip"),
            action: #selector(pinClicked)
        )
        configureButton(
            copyButton,
            title: L10n.tr("scroll.panel.copy"),
            tooltip: L10n.tr("scroll.panel.copy.tooltip"),
            action: #selector(copyClicked)
        )
        configureButton(
            cancelButton,
            title: L10n.tr("scroll.panel.cancel"),
            tooltip: L10n.tr("scroll.panel.cancel.tooltip"),
            action: #selector(cancelClicked)
        )
        copyButton.bezelColor = .controlAccentColor
        row.addArrangedSubview(cancelButton)
        row.addArrangedSubview(saveButton)
        row.addArrangedSubview(pinButton)
        row.addArrangedSubview(copyButton)
        root.addArrangedSubview(makeStateButtonRow())
        root.addArrangedSubview(row)
    }

    private func makeButtonRow() -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 4
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: Self.panelWidth - 20).isActive = true
        return row
    }

    private func makeStateButtonRow() -> NSStackView {
        configureButton(
            continueButton,
            title: L10n.tr("scroll.panel.continue"),
            tooltip: L10n.tr("scroll.panel.continue.tooltip"),
            action: #selector(continueClicked)
        )
        configureButton(
            doneButton,
            title: L10n.tr("scroll.panel.done"),
            tooltip: L10n.tr("scroll.panel.done.tooltip"),
            action: #selector(doneClicked)
        )
        configureButton(
            permissionButton,
            title: L10n.tr("scroll.panel.recheck"),
            tooltip: L10n.tr("scroll.panel.recheck.tooltip"),
            action: #selector(permissionClicked)
        )
        continueButton.isHidden = true
        doneButton.isHidden = true
        permissionButton.isHidden = true
        let stateRow = makeButtonRow()
        stateRow.addArrangedSubview(doneButton)
        stateRow.addArrangedSubview(continueButton)
        stateRow.addArrangedSubview(permissionButton)
        return stateRow
    }

    private func configureButton(_ button: NSButton, title: String, tooltip: String, action: Selector) {
        button.title = title
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.target = self
        button.action = action
    }

    @objc
    private func saveClicked() { onSavePNG?() }
    @objc
    private func pinClicked() { onPin?() }
    @objc
    private func copyClicked() { onCopy?() }
    @objc
    private func doneClicked() { onDone?() }
    @objc
    private func continueClicked() { onContinue?() }
    @objc
    private func permissionClicked() { onPermissionRecheck?() }
    @objc
    private func cancelClicked() { onCancel?() }

    override func cancelOperation(_: Any?) {
        onCancel?()
    }
}
