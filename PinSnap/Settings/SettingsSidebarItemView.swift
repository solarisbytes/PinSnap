import AppKit

struct AppSettingsSnapshot: Equatable {
    var shortcuts: [HotKeyAction: HotKeyShortcut]
    var ignoredBundleIDs: [String]
    var copyAsFileEnabled: Bool
    var magnifierEnabled: Bool = true
    var windowSnappingEnabled: Bool = false
    var autoCheckUpdatesEnabled: Bool = true
    var delayedCaptureSeconds: Int = 3
    var defaultPinShadowEnabled: Bool = true
    var defaultPinCornerRadius: CGFloat = PinGeometry.defaultCornerRadius
    var savePreferences: SavePreferences = .default
    var defaultDirectoryChange: SaveDirectoryChange = .unchanged
    var appLanguage: AppLanguage = .system
    var whiteboardPreferences: WhiteboardPreferences = .default
    var hdrCaptureEnabled: Bool = false
    var mcpServerEnabled: Bool = false
    var mcpServerPort: Int = MCPPreferences.defaultPort
}

enum SettingsTab: String, CaseIterable {
    case general, capturePin, save, shortcuts

    var title: String {
        switch self {
        case .general: L10n.tr("settings.tab.general")
        case .capturePin: L10n.tr("settings.tab.capturePin")
        case .save: L10n.tr("settings.tab.save")
        case .shortcuts: L10n.tr("settings.tab.shortcuts")
        }
    }

    var subtitle: String {
        switch self {
        case .general: L10n.tr("settings.tab.general.subtitle")
        case .capturePin: L10n.tr("settings.tab.capturePin.subtitle")
        case .save: L10n.tr("settings.tab.save.subtitle")
        case .shortcuts: L10n.tr("settings.tab.shortcuts.subtitle")
        }
    }

    var symbolName: String {
        switch self {
        case .general: "gearshape"
        case .capturePin: "viewfinder"
        case .save: "square.and.arrow.down"
        case .shortcuts: "keyboard"
        }
    }
}

/// Interactive sidebar item with SF Symbol icon, title, and adaptive active pill highlight.
@MainActor
final class SettingsSidebarItemView: NSControl {
    let tab: SettingsTab
    private let backgroundView = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { updateHighlight() }
    }

    var isSelected = false {
        didSet { updateHighlight() }
    }

    var onSelect: ((SettingsTab) -> Void)?

    init(tab: SettingsTab) {
        self.tab = tab
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityRole(.button)
        setAccessibilityLabel(tab.title)

        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.wantsLayer = true
        backgroundView.layer?.cornerRadius = 8

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
        iconView.symbolConfiguration = .init(pointSize: 13, weight: .medium)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = tab.title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail

        addSubview(backgroundView)
        addSubview(iconView)
        addSubview(titleLabel)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateHighlight()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func refreshTitle() {
        titleLabel.stringValue = tab.title
        setAccessibilityLabel(tab.title)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlight()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
    }

    override func mouseDown(with _: NSEvent) {
        onSelect?(tab)
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?(tab)
        return true
    }

    private func updateHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelected {
                backgroundView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
                iconView.contentTintColor = .controlAccentColor
                titleLabel.textColor = .labelColor
                titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
            } else if isHovered {
                backgroundView.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
                iconView.contentTintColor = .secondaryLabelColor
                titleLabel.textColor = .labelColor
                titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
            } else {
                backgroundView.layer?.backgroundColor = NSColor.clear.cgColor
                iconView.contentTintColor = .secondaryLabelColor
                titleLabel.textColor = .labelColor.withAlphaComponent(0.88)
                titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
            }
        }
    }
}
