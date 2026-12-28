import Foundation
@testable import PinSnap
import Testing

@MainActor
struct LocalizationTests {
    private func loadStrings(for language: AppLanguage) throws -> [String: String] {
        let bundle = try #require(L10n.localizedBundle(for: language))
        let url = try #require(bundle.url(forResource: "Localizable", withExtension: "strings"))
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: String])
    }

    @Test("zh-Hans and en localization resources exist and have symmetric key sets")
    func localizationKeysAreSymmetricAcrossLanguages() throws {
        let zhStrings = try loadStrings(for: .zhHans)
        let enStrings = try loadStrings(for: .en)
        #expect(!zhStrings.isEmpty)
        #expect(Set(zhStrings.keys) == Set(enStrings.keys))
        #expect(zhStrings["menu.capture"] != enStrings["menu.capture"])
        #expect(enStrings["menu.whiteboard"] == "New Whiteboard Pin")
        #expect(zhStrings["menu.whiteboard"] != enStrings["menu.whiteboard"])
    }

    @Test("English localization contains no CJK characters")
    func englishLocalizationContainsNoCJK() throws {
        let enStrings = try loadStrings(for: .en)
        let cjk = try NSRegularExpression(pattern: #"[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]"#)
        let offenders = enStrings
            .filter { _, value in
                let range = NSRange(value.startIndex ..< value.endIndex, in: value)
                return cjk.firstMatch(in: value, range: range) != nil
            }
            .keys
            .sorted()
        #expect(offenders.isEmpty, "CJK characters remain in en values: \(offenders.joined(separator: ", "))")
        #expect(enStrings["save.format.label"] == "Format:")
    }

    @Test("AppLanguage persistence and system language resolution behave correctly")
    func appLanguagePersistenceAndResolution() throws {
        let suite = "PinSnapTests.L10n.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(L10n.loadPreference(defaults: defaults) == .system)
        L10n.savePreference(.en, defaults: defaults)
        #expect(L10n.loadPreference(defaults: defaults) == .en)
        #expect(L10n.resolveLanguage(preference: .en, preferredLanguages: ["zh-Hans-CN"]) == .en)
        #expect(L10n.resolveLanguage(preference: .zhHans, preferredLanguages: ["en-US"]) == .zhHans)
        #expect(L10n.resolveLanguage(preference: .system, preferredLanguages: ["en-US"]) == .en)
        #expect(L10n.resolveLanguage(preference: .system, preferredLanguages: ["fr-FR"]) == .zhHans)

        let previousOverride = L10n.overrideLanguage
        defer { L10n.overrideLanguage = previousOverride }
        for uiLanguage in [AppLanguage.en, AppLanguage.zhHans] {
            L10n.overrideLanguage = uiLanguage
            #expect(AppLanguage.zhHans.displayTitle == "\u{7B80}\u{4F53}\u{4E2D}\u{6587}")
            #expect(AppLanguage.en.displayTitle == "English")
        }

        #expect(L10n.tr("settings.window.title", language: .en) == "Settings")
        #expect(L10n.tr("settings.window.title", language: .zhHans) != L10n.tr("settings.window.title", language: .en))
        let englishDelayed = L10n.tr("menu.delayedCapture", language: .en)
        #expect(String(format: englishDelayed, 5) == "Delayed Capture (5s)")
        #expect(L10n.tr("whiteboard.error.noScreen", language: .en) == "No available display.")
        #expect(L10n.tr("missing.key", language: .en) == "missing.key")
    }

    @Test("All L10n keys in source exist in zh/en resources with matching placeholders and no inline fallback")
    func sourceLocalizationKeysAndPlaceholdersMatchResources() throws {
        let zhStrings = try loadStrings(for: .zhHans)
        let enStrings = try loadStrings(for: .en)
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("PinSnap", isDirectory: true)
        let enumerator = try #require(FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil
        ))
        let keyPattern = try NSRegularExpression(pattern: #"L10n\s*\.\s*(?:tr|format)\s*\(\s*"([^"]+)""#)
        let fallbackPattern = try NSRegularExpression(pattern: #"L10n\s*\.\s*(?:tr|format)\s*\([^)]*fallback:"#)
        var missingZh: Set<String> = []
        var missingEn: Set<String> = []
        var inlineFallbackFiles: [String] = []
        var usedKeys: Set<String> = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            let nsRange = NSRange(source.startIndex ..< source.endIndex, in: source)
            for match in keyPattern.matches(in: source, range: nsRange) {
                guard let range = Range(match.range(at: 1), in: source) else { continue }
                let key = String(source[range])
                usedKeys.insert(key)
                if zhStrings[key] == nil { missingZh.insert(key) }
                if enStrings[key] == nil { missingEn.insert(key) }
            }
            if fallbackPattern.firstMatch(in: source, range: nsRange) != nil {
                inlineFallbackFiles.append(url.lastPathComponent)
            }
        }
        #expect(usedKeys.count > 100)
        #expect(missingZh.isEmpty)
        #expect(missingEn.isEmpty)
        #expect(inlineFallbackFiles.isEmpty)
        let placeholderPattern = try NSRegularExpression(pattern: #"%(?:\d+\$)?[@dfs]"#)
        for key in usedKeys {
            let zh = zhStrings[key] ?? ""
            let en = enStrings[key] ?? ""
            let zhRange = NSRange(zh.startIndex ..< zh.endIndex, in: zh)
            let enRange = NSRange(en.startIndex ..< en.endIndex, in: en)
            let zhPlaceholders = placeholderPattern.matches(in: zh, range: zhRange).compactMap {
                Range($0.range, in: zh).map { String(zh[$0]) }
            }.sorted()
            let enPlaceholders = placeholderPattern.matches(in: en, range: enRange).compactMap {
                Range($0.range, in: en).map { String(en[$0]) }
            }.sorted()
            #expect(zhPlaceholders == enPlaceholders, "Format placeholders differ for key \(key)")
        }
        let unusedKeys = Set(zhStrings.keys).subtracting(usedKeys)
        #expect(unusedKeys.isEmpty)
    }

    @Test("Swift source contains no CJK characters or punctuation anywhere")
    func swiftSourcesContainNoCJK() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let cjk = try NSRegularExpression(pattern: #"[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]"#)
        var offenders: [String] = []
        for directory in ["PinSnap", "PinSnapTests"] {
            let root = repoRoot.appendingPathComponent(directory, isDirectory: true)
            let enumerator = try #require(FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: nil
            ))
            for case let url as URL in enumerator where url.pathExtension == "swift" {
                let source = try String(contentsOf: url, encoding: .utf8)
                for (index, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    let text = String(line)
                    let range = NSRange(text.startIndex ..< text.endIndex, in: text)
                    if cjk.firstMatch(in: text, range: range) != nil {
                        offenders.append("\(url.lastPathComponent):\(index + 1)")
                    }
                }
            }
        }
        #expect(offenders.isEmpty, "CJK characters or punctuation remain: \(offenders.joined(separator: ", "))")
    }
}
