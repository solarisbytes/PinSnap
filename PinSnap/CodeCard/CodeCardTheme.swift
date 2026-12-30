import CoreGraphics
import Foundation

enum CodeTokenKind: String, CaseIterable, Hashable, Sendable {
    case plain
    case comment
    case keyword
    case string
    case number
    case type
    case function
    case `operator`
    case preprocessor
}

enum CodeCardThemeID: String, CaseIterable, Identifiable, Equatable, Sendable {
    case xcodeDark
    case xcodeLight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xcodeDark: "Xcode Dark"
        case .xcodeLight: "Xcode Light"
        }
    }
}

struct CodeCardTheme: Equatable, Sendable {
    let id: CodeCardThemeID
    let displayName: String
    let isDark: Bool
    let windowBackground: SRGBColor
    let titleBarText: SRGBColor
    let foreground: SRGBColor
    let lineNumber: SRGBColor
    let windowBorder: SRGBColor
    let highlightLineFill: SRGBColor
    let highlightAccentBar: SRGBColor
    let diffAddedFill: SRGBColor
    let diffAddedGutter: SRGBColor
    let diffRemovedFill: SRGBColor
    let diffRemovedGutter: SRGBColor
    let tokenColors: [CodeTokenKind: SRGBColor]

    func color(for kind: CodeTokenKind) -> SRGBColor {
        tokenColors[kind] ?? foreground
    }

    static func theme(for id: CodeCardThemeID) -> CodeCardTheme {
        switch id {
        case .xcodeDark: xcodeDark
        case .xcodeLight: xcodeLight
        }
    }

    private static func hex(_ value: String, alpha: CGFloat = 1.0) -> SRGBColor {
        guard let parsed = ColorConversion.parseHex(value)?.color else {
            return SRGBColor(red: 1, green: 1, blue: 1, alpha: alpha)
        }
        return SRGBColor(red: parsed.red, green: parsed.green, blue: parsed.blue, alpha: alpha)
    }

    private static let xcodeDark = CodeCardTheme(
        id: .xcodeDark,
        displayName: "Xcode Dark",
        isDark: true,
        windowBackground: hex("#1F1F24"),
        titleBarText: hex("#9A9AA6"),
        foreground: hex("#FFFFFF"),
        lineNumber: hex("#6C6C78"),
        windowBorder: hex("#FFFFFF", alpha: 0.14),
        highlightLineFill: hex("#3B82F6", alpha: 0.18),
        highlightAccentBar: hex("#60A5FA"),
        diffAddedFill: hex("#22C55E", alpha: 0.16),
        diffAddedGutter: hex("#4ADE80"),
        diffRemovedFill: hex("#EF4444", alpha: 0.16),
        diffRemovedGutter: hex("#F87171"),
        tokenColors: [
            .plain: hex("#FFFFFF"),
            .comment: hex("#6C7986"),
            .keyword: hex("#FC5FA3"),
            .string: hex("#FC6A5D"),
            .number: hex("#D0BF69"),
            .type: hex("#5DD8FF"),
            .function: hex("#A167E6"),
            .operator: hex("#FFFFFF"),
            .preprocessor: hex("#FD8F3F")
        ]
    )

    private static let xcodeLight = CodeCardTheme(
        id: .xcodeLight,
        displayName: "Xcode Light",
        isDark: false,
        windowBackground: hex("#FFFFFF"),
        titleBarText: hex("#5F6368"),
        foreground: hex("#1D1D1F"),
        lineNumber: hex("#A0A0A8"),
        windowBorder: hex("#000000", alpha: 0.12),
        highlightLineFill: hex("#2563EB", alpha: 0.11),
        highlightAccentBar: hex("#2563EB"),
        diffAddedFill: hex("#16A34A", alpha: 0.13),
        diffAddedGutter: hex("#15803D"),
        diffRemovedFill: hex("#DC2626", alpha: 0.12),
        diffRemovedGutter: hex("#B91C1C"),
        tokenColors: [
            .plain: hex("#1D1D1F"),
            .comment: hex("#5D6C79"),
            .keyword: hex("#9B2393"),
            .string: hex("#C41A16"),
            .number: hex("#1C00CF"),
            .type: hex("#0B4F79"),
            .function: hex("#326D74"),
            .operator: hex("#1D1D1F"),
            .preprocessor: hex("#643820")
        ]
    )
}
