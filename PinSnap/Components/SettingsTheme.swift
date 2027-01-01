import AppKit

/// Native semantic color tokens for Settings surfaces and controls.
@MainActor
enum SettingsPalette {
    static let windowBackground: NSColor = .windowBackgroundColor
    static let contentBackground: NSColor = .windowBackgroundColor
    static let cardBackground: NSColor = .controlBackgroundColor
    static let cardBorder: NSColor = .separatorColor
    static let separator: NSColor = .separatorColor
    static let label: NSColor = .labelColor
    static let secondary: NSColor = .secondaryLabelColor
    static let tertiary: NSColor = .tertiaryLabelColor
    static let accent: NSColor = .controlAccentColor
    static let accentSoft: NSColor = .controlAccentColor.withAlphaComponent(0.22)
    static let red: NSColor = .systemRed
    static let keycapBackground: NSColor = .controlBackgroundColor
    static let keycapBorder: NSColor = .separatorColor
    static let keycapShadow: NSColor = .shadowColor.withAlphaComponent(0.14)

    static func resolved(_ color: NSColor, appearance: NSAppearance) -> NSColor {
        var result = color
        appearance.performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.sRGB) ?? color
        }
        return result
    }
}
