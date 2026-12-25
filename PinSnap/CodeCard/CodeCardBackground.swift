import CoreGraphics
import Foundation

enum CodeCardGradientPreset: String, CaseIterable, Identifiable, Equatable, Sendable {
    case hyper
    case sunset
    case ocean
    case midnight
    case violet
    case emerald
    case slate
    case amber

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hyper: L10n.tr("codeCard.gradient.hyper", fallback: "霓虹紫红")
        case .sunset: L10n.tr("codeCard.gradient.sunset", fallback: "日落橙粉")
        case .ocean: L10n.tr("codeCard.gradient.ocean", fallback: "深海青蓝")
        case .midnight: L10n.tr("codeCard.gradient.midnight", fallback: "午夜极光")
        case .violet: L10n.tr("codeCard.gradient.violet", fallback: "雾紫蓝")
        case .emerald: L10n.tr("codeCard.gradient.emerald", fallback: "翡翠青")
        case .slate: L10n.tr("codeCard.gradient.slate", fallback: "冷峻灰蓝")
        case .amber: L10n.tr("codeCard.gradient.amber", fallback: "琥珀暖金")
        }
    }

    var startColor: SRGBColor {
        let hex = switch self {
        case .hyper: "#EC4899"
        case .sunset: "#F97316"
        case .ocean: "#06B6D4"
        case .midnight: "#1E293B"
        case .violet: "#6366F1"
        case .emerald: "#10B981"
        case .slate: "#475569"
        case .amber: "#F59E0B"
        }
        return ColorConversion.parseHex(hex)?.color ?? .blue
    }

    var endColor: SRGBColor {
        let hex = switch self {
        case .hyper: "#6366F1"
        case .sunset: "#DB2777"
        case .ocean: "#2563EB"
        case .midnight: "#0F172A"
        case .violet: "#A855F7"
        case .emerald: "#0F766E"
        case .slate: "#1E293B"
        case .amber: "#EA580C"
        }
        return ColorConversion.parseHex(hex)?.color ?? .black
    }

    var angleDegrees: CGFloat {
        switch self {
        case .hyper: 135
        case .sunset: 120
        case .ocean: 140
        case .midnight: 160
        case .violet: 130
        case .emerald: 135
        case .slate: 150
        case .amber: 125
        }
    }
}

enum CodeCardBackgroundStyle: Equatable, Sendable {
    static let defaultSolidHex = "#1E293B"

    case gradient(CodeCardGradientPreset)
    case solid(hex: String)
    case transparent

    var isTransparent: Bool {
        if case .transparent = self { return true }
        return false
    }

    var normalizedSolidHex: String {
        if case let .solid(hex) = self, let parsed = ColorConversion.parseHex(hex) {
            return parsed.hex
        }
        return Self.defaultSolidHex
    }
}

enum CodeCardWindowChromeStyle: String, CaseIterable, Equatable, Sendable {
    case followTheme
    case dark
    case light

    var displayTitle: String {
        switch self {
        case .followTheme: L10n.tr("codeCard.chrome.followTheme", fallback: "跟随主题")
        case .dark: L10n.tr("codeCard.chrome.dark", fallback: "深色窗口")
        case .light: L10n.tr("codeCard.chrome.light", fallback: "浅色窗口")
        }
    }

    func resolvedIsDark(for theme: CodeCardTheme) -> Bool {
        switch self {
        case .followTheme: theme.isDark
        case .dark: true
        case .light: false
        }
    }

    func resolvedContentTheme(for theme: CodeCardTheme) -> CodeCardTheme {
        switch self {
        case .followTheme:
            theme
        case .dark:
            theme.isDark ? theme : CodeCardTheme.theme(for: .xcodeDark)
        case .light:
            theme.isDark ? CodeCardTheme.theme(for: .xcodeLight) : theme
        }
    }

    func resolvedWindowBackground(for theme: CodeCardTheme) -> SRGBColor {
        switch self {
        case .followTheme: theme.windowBackground
        case .dark: theme.isDark ? theme.windowBackground : SRGBColor(red: 0.11, green: 0.12, blue: 0.15)
        case .light: theme.isDark ? SRGBColor(red: 0.98, green: 0.98, blue: 0.99) : theme.windowBackground
        }
    }

    func resolvedTitleTextColor(for theme: CodeCardTheme) -> SRGBColor {
        switch self {
        case .followTheme: theme.titleBarText
        case .dark: SRGBColor(red: 0.65, green: 0.67, blue: 0.74)
        case .light: SRGBColor(red: 0.36, green: 0.38, blue: 0.42)
        }
    }

    func resolvedBorderColor(for theme: CodeCardTheme) -> SRGBColor {
        switch self {
        case .followTheme: theme.windowBorder
        case .dark: SRGBColor(red: 1, green: 1, blue: 1, alpha: 0.14)
        case .light: SRGBColor(red: 0, green: 0, blue: 0, alpha: 0.12)
        }
    }
}
