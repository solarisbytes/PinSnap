import Foundation
@testable import PinSnap
import Testing

@MainActor
struct LocalizationM3Tests {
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

        #expect(L10n.tr("settings.window.title", language: .en, fallback: "偏好设置") == "Settings")
        #expect(L10n.tr("settings.window.title", language: .zhHans, fallback: "Settings") == "偏好设置")
        let englishDelayed = L10n.tr("menu.delayedCapture", language: .en, fallback: "")
        #expect(String(format: englishDelayed, 5) == "Delayed Capture (5s)")
        #expect(L10n.tr("whiteboard.error.noScreen", language: .en, fallback: "") == "No available display.")
    }
}
