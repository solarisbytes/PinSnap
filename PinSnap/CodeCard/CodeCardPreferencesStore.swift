import AppKit
import CoreText
import Foundation

@MainActor
final class CodeCardPreferencesStore {
    private enum Key {
        static let themeID = "codeCard.themeID"
        static let bgMode = "codeCard.backgroundMode"
        static let solidHex = "codeCard.solidHex"
        static let lastNonTransparentSolidHex = "codeCard.lastNonTransparentSolidHex"
        static let padding = "codeCard.padding"
        static let cornerRadius = "codeCard.cornerRadius"
        static let fontSize = "codeCard.fontSize"
        static let fontName = "codeCard.fontName"
        static let showLineNumbers = "codeCard.showLineNumbers"
        static let widthMode = "codeCard.widthMode"
        static let customCardWidth = "codeCard.customCardWidth"
        static let tabWidth = "codeCard.tabWidth"
        static let exportScale = "codeCard.exportScale"
        static let lastManualLanguage = "codeCard.lastManualLanguage"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> CodeCardStyle {
        let themeID = defaults.string(forKey: Key.themeID)
            .flatMap(CodeCardThemeID.init(rawValue:)) ?? .xcodeDark
        let backgroundStyle = loadBackgroundStyle()
        let padding = defaults.object(forKey: Key.padding) != nil
            ? CGFloat(defaults.double(forKey: Key.padding))
            : CodeCardStyle.defaultPadding
        let cornerRadius = defaults.object(forKey: Key.cornerRadius) != nil
            ? CGFloat(defaults.double(forKey: Key.cornerRadius))
            : CodeCardStyle.defaultCornerRadius
        let fontSize = defaults.object(forKey: Key.fontSize) != nil
            ? CGFloat(defaults.double(forKey: Key.fontSize))
            : CodeCardStyle.defaultFontSize
        let fontName = defaults.string(forKey: Key.fontName) ?? CodeCardStyle.defaultFontName
        let showLineNumbers = defaults.object(forKey: Key.showLineNumbers) != nil
            ? defaults.bool(forKey: Key.showLineNumbers)
            : true
        let widthMode = defaults.string(forKey: Key.widthMode)
            .flatMap(CodeCardWidthMode.init(rawValue:)) ?? .auto
        let customCardWidth = loadCustomCardWidth()
        let tabWidth = defaults.object(forKey: Key.tabWidth) != nil ? defaults.integer(forKey: Key.tabWidth) : 4
        let exportScale = defaults.object(forKey: Key.exportScale) != nil
            ? (CodeCardExportScale(rawValue: defaults.integer(forKey: Key.exportScale)) ?? .twoX)
            : .twoX
        let lastLanguage = defaults.string(forKey: Key.lastManualLanguage)
            .flatMap(CodeLanguage.init(rawValue:)) ?? .auto

        return CodeCardStyle.normalized(
            themeID: themeID,
            backgroundStyle: backgroundStyle,
            padding: padding,
            cornerRadius: cornerRadius,
            fontSize: fontSize,
            fontName: fontName,
            showLineNumbers: showLineNumbers,
            widthMode: widthMode,
            customCardWidth: customCardWidth,
            tabWidth: tabWidth,
            exportScale: exportScale,
            lastManualLanguage: lastLanguage
        )
    }

    func save(_ style: CodeCardStyle) {
        let normalized = CodeCardStyle.normalized(
            themeID: style.themeID,
            backgroundStyle: style.backgroundStyle,
            padding: style.padding,
            cornerRadius: style.cornerRadius,
            fontSize: style.fontSize,
            fontName: style.fontName,
            showLineNumbers: style.showLineNumbers,
            widthMode: style.widthMode,
            customCardWidth: style.customCardWidth,
            tabWidth: style.tabWidth,
            exportScale: style.exportScale,
            lastManualLanguage: style.lastManualLanguage
        )
        defaults.set(normalized.themeID.rawValue, forKey: Key.themeID)
        saveBackgroundStyle(normalized.backgroundStyle)
        defaults.set(Double(normalized.padding), forKey: Key.padding)
        defaults.set(Double(normalized.cornerRadius), forKey: Key.cornerRadius)
        defaults.set(Double(normalized.fontSize), forKey: Key.fontSize)
        defaults.set(normalized.fontName, forKey: Key.fontName)
        defaults.set(normalized.showLineNumbers, forKey: Key.showLineNumbers)
        defaults.set(normalized.widthMode.rawValue, forKey: Key.widthMode)
        if let customCardWidth = normalized.customCardWidth {
            defaults.set(Double(customCardWidth), forKey: Key.customCardWidth)
        } else {
            defaults.removeObject(forKey: Key.customCardWidth)
        }
        defaults.set(normalized.tabWidth, forKey: Key.tabWidth)
        defaults.set(normalized.exportScale.rawValue, forKey: Key.exportScale)
        defaults.set(normalized.lastManualLanguage.rawValue, forKey: Key.lastManualLanguage)
    }

    func loadLastNonTransparentBackgroundStyle() -> CodeCardBackgroundStyle {
        let rawHex = defaults.string(forKey: Key.lastNonTransparentSolidHex)
            ?? defaults.string(forKey: Key.solidHex)
        return .solid(hex: normalizedSolidHex(rawHex))
    }

    private func loadCustomCardWidth() -> CGFloat? {
        guard let number = defaults.object(forKey: Key.customCardWidth) as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID()
        else { return nil }
        return CodeCardStyle.sanitizedCustomCardWidth(CGFloat(number.doubleValue))
    }

    private func loadBackgroundStyle() -> CodeCardBackgroundStyle {
        if defaults.string(forKey: Key.bgMode) == "transparent" {
            return .transparent
        }
        let rawHex = defaults.string(forKey: Key.solidHex)
            ?? defaults.string(forKey: Key.lastNonTransparentSolidHex)
        return .solid(hex: normalizedSolidHex(rawHex))
    }

    private func normalizedSolidHex(_ rawHex: String?) -> String {
        guard let rawHex, let parsed = ColorConversion.parseHex(rawHex) else {
            return CodeCardBackgroundStyle.defaultSolidHex
        }
        return parsed.hex
    }

    private func saveBackgroundStyle(_ style: CodeCardBackgroundStyle) {
        switch style {
        case let .solid(hex):
            defaults.set("solid", forKey: Key.bgMode)
            defaults.set(hex, forKey: Key.solidHex)
            defaults.set(hex, forKey: Key.lastNonTransparentSolidHex)
        case .transparent:
            defaults.set("transparent", forKey: Key.bgMode)
        }
    }
}

enum CodeCardFontCatalog {
    private static let preferredNames = ["SFMono-Regular", "Menlo-Regular", "Monaco"]

    @MainActor
    static func availableMonospaceFontNames() -> [String] {
        let rawNames = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        let filtered = rawNames.filter { name in
            let lower = name.lowercased()
            return !lower.contains("italic") && !lower.contains("oblique")
        }
        let availableSet = Set(filtered)
        var ordered: [String] = []
        var seen: Set<String> = []
        if seen.insert(CodeCardStyle.defaultFontName).inserted {
            ordered.append(CodeCardStyle.defaultFontName)
        }
        for preferred in preferredNames where availableSet.contains(preferred) {
            if seen.insert(preferred).inserted {
                ordered.append(preferred)
            }
        }
        for name in filtered.sorted() where !name.hasPrefix(".") {
            if seen.insert(name).inserted {
                ordered.append(name)
            }
        }
        return ordered
    }

    nonisolated static func resolveCTFont(named fontName: String, size: CGFloat) -> CTFont {
        let safeSize = max(CodeCardStyle.minFontSize, min(size, CodeCardStyle.maxFontSize))
        if fontName == CodeCardStyle.defaultFontName {
            return CTFontCreateUIFontForLanguage(.userFixedPitch, safeSize, nil)
                ?? CTFontCreateWithName("Menlo-Regular" as CFString, safeSize, nil)
        }
        let candidate = CTFontCreateWithName(fontName as CFString, safeSize, nil)
        let resolvedName = CTFontCopyPostScriptName(candidate) as String
        if resolvedName.caseInsensitiveCompare(fontName) == .orderedSame {
            return candidate
        }
        return CTFontCreateUIFontForLanguage(.userFixedPitch, safeSize, nil)
            ?? CTFontCreateWithName("Menlo-Regular" as CFString, safeSize, nil)
    }

    static func resolveNSFont(named fontName: String, size: CGFloat) -> NSFont {
        let safeSize = max(CodeCardStyle.minFontSize, min(size, CodeCardStyle.maxFontSize))
        if fontName == CodeCardStyle.defaultFontName {
            return NSFont.monospacedSystemFont(ofSize: safeSize, weight: .regular)
        }
        return NSFont(name: fontName, size: safeSize) ?? NSFont.monospacedSystemFont(ofSize: safeSize, weight: .regular)
    }
}
