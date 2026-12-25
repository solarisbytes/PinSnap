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

    @Test("zh-Hans 与 en 本地化资源均存在且 key 集合完全对称")
    func localizationKeysAreSymmetricAcrossLanguages() throws {
        let zhStrings = try loadStrings(for: .zhHans)
        let enStrings = try loadStrings(for: .en)
        #expect(!zhStrings.isEmpty)
        #expect(Set(zhStrings.keys) == Set(enStrings.keys))
        #expect(zhStrings["menu.capture"] != enStrings["menu.capture"])
        #expect(enStrings["menu.whiteboard"] == "New Whiteboard Pin")
        #expect(zhStrings["menu.whiteboard"] == "新建白板贴图")
    }

    @Test("AppLanguage 持久化与系统语言解析行为正确")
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

        #expect(L10n.tr("settings.window.title", language: .en) == "Settings")
        #expect(L10n.tr("settings.window.title", language: .zhHans) == "偏好设置")
        let englishDelayed = L10n.tr("menu.delayedCapture", language: .en)
        #expect(String(format: englishDelayed, 5) == "Delayed Capture (5s)")
        #expect(L10n.tr("whiteboard.error.noScreen", language: .en) == "No available display.")
        #expect(L10n.tr("missing.key", language: .en) == "missing.key")
    }

    @Test("源码中所有 L10n key 均存在于中英资源，占位符一致且不再内联 fallback")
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
            #expect(zhPlaceholders == enPlaceholders, "key \(key) 的格式占位符不一致")
        }
        let unusedKeys = Set(zhStrings.keys).subtracting(usedKeys)
        #expect(unusedKeys.isEmpty)
    }

    @Test("生产 Swift 源码不再硬编码中文或中文标点（日志与注释除外）")
    func productionSwiftHasNoHardcodedChinese() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("PinSnap", isDirectory: true)
        let enumerator = try #require(FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil
        ))
        let cjk = try NSRegularExpression(pattern: #""[^"]*[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef][^"]*""#)
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let text = String(line)
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.contains("logger.") { continue }
                let range = NSRange(text.startIndex ..< text.endIndex, in: text)
                if cjk.firstMatch(in: text, range: range) != nil {
                    offenders.append("\(url.lastPathComponent):\(index + 1)")
                }
            }
        }
        #expect(offenders.isEmpty, "仍存在硬编码中文或中文标点：\(offenders.joined(separator: ", "))")
    }
}
