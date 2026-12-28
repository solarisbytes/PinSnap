import Foundation

enum AppLanguage: String, CaseIterable, Equatable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en

    var displayTitle: String {
        switch self {
        case .system: L10n.tr("settings.language.system")
        case .zhHans, .en:
            Locale(identifier: rawValue).localizedString(forIdentifier: rawValue) ?? rawValue
        }
    }
}

/// Lightweight bilingual localization entry point: supports in-app language switching and locks a deterministic default
/// language in the unit-test host.
enum L10n {
    static let defaultsKey = "app.language"

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    @MainActor
    static var overrideLanguage: AppLanguage?

    static func loadPreference(defaults: UserDefaults = .standard) -> AppLanguage {
        if isRunningUnitTests, defaults === UserDefaults.standard { return .system }
        guard let raw = defaults.string(forKey: defaultsKey),
              let language = AppLanguage(rawValue: raw)
        else { return .system }
        return language
    }

    static func savePreference(_ language: AppLanguage, defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: defaultsKey)
    }

    static func resolveLanguage(
        preference: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        switch preference {
        case .zhHans, .en:
            return preference
        case .system:
            for tag in preferredLanguages {
                let lower = tag.lowercased()
                if lower.hasPrefix("zh") { return .zhHans }
                if lower.hasPrefix("en") { return .en }
            }
            return .zhHans
        }
    }

    static func currentResolvedLanguage(defaults: UserDefaults = .standard) -> AppLanguage {
        let pref = loadPreference(defaults: defaults)
        let languages = isRunningUnitTests ? ["zh-Hans"] : Locale.preferredLanguages
        return resolveLanguage(preference: pref, preferredLanguages: languages)
    }

    static func localizedBundle(for language: AppLanguage, in bundle: Bundle = .main) -> Bundle? {
        let resolved = language == .system ? resolveLanguage(preference: .system) : language
        let resourceName = resolved == .en ? "en" : "zh-Hans"
        guard let path = bundle.path(forResource: resourceName, ofType: "lproj") else {
            return nil
        }
        return Bundle(path: path)
    }

    static func tr(_ key: String) -> String {
        let language = effectiveLanguage()
        return tr(key, language: language)
    }

    static func tr(_ key: String, language: AppLanguage, in bundle: Bundle = .main) -> String {
        guard let lproj = localizedBundle(for: language, in: bundle) else {
            return key
        }
        let value = lproj.localizedString(forKey: key, value: nil, table: nil)
        return value == key ? key : value
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        let template = tr(key)
        return String(format: template, locale: currentLocale(), arguments: args)
    }

    static func currentLocale() -> Locale {
        let resolved = effectiveLanguage()
        return Locale(identifier: resolved == .en ? "en_US" : "zh_Hans")
    }

    private static func effectiveLanguage() -> AppLanguage {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                if let override = overrideLanguage {
                    return resolveLanguage(preference: override)
                }
                return currentResolvedLanguage()
            }
        }
        return currentResolvedLanguage()
    }
}
