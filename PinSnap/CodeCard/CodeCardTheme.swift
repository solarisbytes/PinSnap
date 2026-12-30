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
    case dracula
    case oneDark
    case githubDark
    case githubLight
    case nord
    case tokyoNight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xcodeDark: "Xcode Dark"
        case .xcodeLight: "Xcode Light"
        case .dracula: "Dracula"
        case .oneDark: "One Dark"
        case .githubDark: "GitHub Dark"
        case .githubLight: "GitHub Light"
        case .nord: "Nord"
        case .tokyoNight: "Tokyo Night"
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
        case .dracula: dracula
        case .oneDark: oneDark
        case .githubDark: githubDark
        case .githubLight: githubLight
        case .nord: nord
        case .tokyoNight: tokyoNight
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

    private static let dracula = CodeCardTheme(
        id: .dracula,
        displayName: "Dracula",
        isDark: true,
        windowBackground: hex("#282A36"),
        titleBarText: hex("#B6B8C8"),
        foreground: hex("#F8F8F2"),
        lineNumber: hex("#6272A4"),
        windowBorder: hex("#FFFFFF", alpha: 0.12),
        highlightLineFill: hex("#BD93F9", alpha: 0.18),
        highlightAccentBar: hex("#BD93F9"),
        diffAddedFill: hex("#50FA7B", alpha: 0.14),
        diffAddedGutter: hex("#50FA7B"),
        diffRemovedFill: hex("#FF5555", alpha: 0.16),
        diffRemovedGutter: hex("#FF5555"),
        tokenColors: [
            .plain: hex("#F8F8F2"),
            .comment: hex("#6272A4"),
            .keyword: hex("#FF79C6"),
            .string: hex("#F1FA8C"),
            .number: hex("#BD93F9"),
            .type: hex("#8BE9FD"),
            .function: hex("#50FA7B"),
            .operator: hex("#FF79C6"),
            .preprocessor: hex("#FFB86C")
        ]
    )

    private static let oneDark = CodeCardTheme(
        id: .oneDark,
        displayName: "One Dark",
        isDark: true,
        windowBackground: hex("#282C34"),
        titleBarText: hex("#9CA3AF"),
        foreground: hex("#ABB2BF"),
        lineNumber: hex("#5C6370"),
        windowBorder: hex("#FFFFFF", alpha: 0.12),
        highlightLineFill: hex("#61AFEF", alpha: 0.16),
        highlightAccentBar: hex("#61AFEF"),
        diffAddedFill: hex("#98C379", alpha: 0.16),
        diffAddedGutter: hex("#98C379"),
        diffRemovedFill: hex("#E06C75", alpha: 0.16),
        diffRemovedGutter: hex("#E06C75"),
        tokenColors: [
            .plain: hex("#ABB2BF"),
            .comment: hex("#5C6370"),
            .keyword: hex("#C678DD"),
            .string: hex("#98C379"),
            .number: hex("#D19A66"),
            .type: hex("#E5C07B"),
            .function: hex("#61AFEF"),
            .operator: hex("#56B6C2"),
            .preprocessor: hex("#E06C75")
        ]
    )

    private static let githubDark = CodeCardTheme(
        id: .githubDark,
        displayName: "GitHub Dark",
        isDark: true,
        windowBackground: hex("#0D1117"),
        titleBarText: hex("#8B949E"),
        foreground: hex("#E6EDF3"),
        lineNumber: hex("#6E7681"),
        windowBorder: hex("#30363D"),
        highlightLineFill: hex("#388BFD", alpha: 0.18),
        highlightAccentBar: hex("#58A6FF"),
        diffAddedFill: hex("#2EA043", alpha: 0.18),
        diffAddedGutter: hex("#3FB950"),
        diffRemovedFill: hex("#F85149", alpha: 0.18),
        diffRemovedGutter: hex("#F85149"),
        tokenColors: [
            .plain: hex("#E6EDF3"),
            .comment: hex("#8B949E"),
            .keyword: hex("#FF7B72"),
            .string: hex("#A5D6FF"),
            .number: hex("#79C0FF"),
            .type: hex("#FFA657"),
            .function: hex("#D2A8FF"),
            .operator: hex("#FF7B72"),
            .preprocessor: hex("#79C0FF")
        ]
    )

    private static let githubLight = CodeCardTheme(
        id: .githubLight,
        displayName: "GitHub Light",
        isDark: false,
        windowBackground: hex("#FFFFFF"),
        titleBarText: hex("#57606A"),
        foreground: hex("#24292F"),
        lineNumber: hex("#8C959F"),
        windowBorder: hex("#D0D7DE"),
        highlightLineFill: hex("#0969DA", alpha: 0.1),
        highlightAccentBar: hex("#0969DA"),
        diffAddedFill: hex("#2DA44E", alpha: 0.14),
        diffAddedGutter: hex("#1A7F37"),
        diffRemovedFill: hex("#CF222E", alpha: 0.12),
        diffRemovedGutter: hex("#CF222E"),
        tokenColors: [
            .plain: hex("#24292F"),
            .comment: hex("#6E7781"),
            .keyword: hex("#CF222E"),
            .string: hex("#0A3069"),
            .number: hex("#0550AE"),
            .type: hex("#953800"),
            .function: hex("#8250DF"),
            .operator: hex("#CF222E"),
            .preprocessor: hex("#0550AE")
        ]
    )

    private static let nord = CodeCardTheme(
        id: .nord,
        displayName: "Nord",
        isDark: true,
        windowBackground: hex("#2E3440"),
        titleBarText: hex("#A7B1C2"),
        foreground: hex("#ECEFF4"),
        lineNumber: hex("#616E88"),
        windowBorder: hex("#4C566A", alpha: 0.6),
        highlightLineFill: hex("#88C0D0", alpha: 0.16),
        highlightAccentBar: hex("#88C0D0"),
        diffAddedFill: hex("#A3BE8C", alpha: 0.16),
        diffAddedGutter: hex("#A3BE8C"),
        diffRemovedFill: hex("#BF616A", alpha: 0.18),
        diffRemovedGutter: hex("#BF616A"),
        tokenColors: [
            .plain: hex("#ECEFF4"),
            .comment: hex("#616E88"),
            .keyword: hex("#81A1C1"),
            .string: hex("#A3BE8C"),
            .number: hex("#B48EAD"),
            .type: hex("#8FBCBB"),
            .function: hex("#88C0D0"),
            .operator: hex("#81A1C1"),
            .preprocessor: hex("#D08770")
        ]
    )

    private static let tokyoNight = CodeCardTheme(
        id: .tokyoNight,
        displayName: "Tokyo Night",
        isDark: true,
        windowBackground: hex("#1A1B26"),
        titleBarText: hex("#9AA5CE"),
        foreground: hex("#C0CAF5"),
        lineNumber: hex("#565F89"),
        windowBorder: hex("#FFFFFF", alpha: 0.12),
        highlightLineFill: hex("#7AA2F7", alpha: 0.18),
        highlightAccentBar: hex("#7AA2F7"),
        diffAddedFill: hex("#9ECE6A", alpha: 0.15),
        diffAddedGutter: hex("#9ECE6A"),
        diffRemovedFill: hex("#F7768E", alpha: 0.16),
        diffRemovedGutter: hex("#F7768E"),
        tokenColors: [
            .plain: hex("#C0CAF5"),
            .comment: hex("#565F89"),
            .keyword: hex("#BB9AF7"),
            .string: hex("#9ECE6A"),
            .number: hex("#FF9E64"),
            .type: hex("#2AC3DE"),
            .function: hex("#7AA2F7"),
            .operator: hex("#89DDFF"),
            .preprocessor: hex("#E0AF68")
        ]
    )
}
