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
    case general
    case capturePin
    case save
    case shortcuts
    case mcp

    var title: String {
        switch self {
        case .general: L10n.tr("settings.tab.general")
        case .capturePin: L10n.tr("settings.tab.capturePin")
        case .save: L10n.tr("settings.tab.save")
        case .shortcuts: L10n.tr("settings.tab.shortcuts")
        case .mcp: L10n.tr("settings.tab.mcp")
        }
    }

    var symbolName: String {
        switch self {
        case .general: "gearshape"
        case .capturePin: "viewfinder"
        case .save: "square.and.arrow.down"
        case .shortcuts: "keyboard"
        case .mcp: "network"
        }
    }
}
