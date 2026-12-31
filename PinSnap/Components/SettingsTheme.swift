import AppKit

/// Design tokens mirrored from `Design/settings-redesign.html`.
/// Dynamic colors resolve per appearance so light/dark follow the window theme.
@MainActor
enum SettingsPalette {
    static let windowBackground = dynamic(light: 0xF5F5F7, dark: 0x1E1E1E)
    static let contentBackground = windowBackground
    static let sidebarBackground = dynamic(light: 0xEDEDF0, dark: 0x27272A)
    static let cardBackground = dynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
    static let cardBorder = dynamic(
        light: 0x000000,
        dark: 0xFFFFFF,
        lightAlpha: 0.075,
        darkAlpha: 0.085
    )
    static let separator = dynamic(
        light: 0x3C3C43,
        dark: 0xFFFFFF,
        lightAlpha: 0.12,
        darkAlpha: 0.11
    )
    static let label = dynamic(light: 0x1D1D1F, dark: 0xF5F5F7)
    static let secondary = dynamic(light: 0x6E6E73, dark: 0xA1A1A6)
    static let tertiary = dynamic(light: 0x8E8E93, dark: 0x8E8E93)
    static let controlBackground = dynamic(light: 0xFFFFFF, dark: 0x3A3A3C)
    static let controlBorder = dynamic(
        light: 0x000000,
        dark: 0xFFFFFF,
        lightAlpha: 0.16,
        darkAlpha: 0.18
    )
    static let fieldBackground = dynamic(light: 0xFFFFFF, dark: 0x323234)
    static let hover = dynamic(
        light: 0x787880,
        dark: 0xFFFFFF,
        lightAlpha: 0.12,
        darkAlpha: 0.08
    )
    static let selected = dynamic(
        light: 0x787880,
        dark: 0xFFFFFF,
        lightAlpha: 0.17,
        darkAlpha: 0.14
    )
    static let accent = dynamic(light: 0x007AFF, dark: 0x0A84FF)
    static let accentSoft = dynamic(
        light: 0x007AFF,
        dark: 0x0A84FF,
        lightAlpha: 0.16,
        darkAlpha: 0.22
    )
    static let switchOff = dynamic(
        light: 0x787880,
        dark: 0x787880,
        lightAlpha: 0.32,
        darkAlpha: 0.44
    )
    static let dotOff = dynamic(light: 0xB8B8BD, dark: 0x636366)
    static let green = dynamic(light: 0x34C759, dark: 0x30D158)
    static let orange = dynamic(light: 0xFF9500, dark: 0xFF9F0A)
    static let red = dynamic(light: 0xFF3B30, dark: 0xFF453A)
    static let keycapBackground = dynamic(light: 0xFFFFFF, dark: 0x3A3A3C)
    static let keycapBorder = dynamic(
        light: 0x000000,
        dark: 0xFFFFFF,
        lightAlpha: 0.18,
        darkAlpha: 0.20
    )
    static let controlShadow = dynamic(
        light: 0x000000,
        dark: 0x000000,
        lightAlpha: 0.08,
        darkAlpha: 0.4
    )
    static let thumbShadow = dynamic(
        light: 0x000000,
        dark: 0x000000,
        lightAlpha: 0.28,
        darkAlpha: 0.28
    )
    static let thumbBorder = dynamic(
        light: 0x000000,
        dark: 0x000000,
        lightAlpha: 0.15,
        darkAlpha: 0.15
    )
    static let keycapShadow = dynamic(
        light: 0x000000,
        dark: 0x000000,
        lightAlpha: 0.07,
        darkAlpha: 0.3
    )

    static func resolved(_ color: NSColor, appearance: NSAppearance) -> NSColor {
        var result = color
        appearance.performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.sRGB) ?? color
        }
        return result
    }

    private static func dynamic(
        light: UInt32,
        dark: UInt32,
        lightAlpha: CGFloat = 1,
        darkAlpha: CGFloat = 1
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha
            )
        }
    }
}

@MainActor
enum SettingsFocusRing {
    static func draw(
        in bounds: NSRect,
        cornerRadius: CGFloat,
        appearance: NSAppearance,
        lineWidth: CGFloat = 2.5
    ) {
        let color = SettingsPalette.resolved(SettingsPalette.accentSoft, appearance: appearance)
        let inset = lineWidth / 2
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let radius = max(0, cornerRadius - inset)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }
}
