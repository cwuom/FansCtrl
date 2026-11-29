import Foundation
import Testing
@testable import MacStewardApp

@Suite(.serialized) struct AppLanguageTests {
    private func makePreference() -> (LanguagePreference, cleanup: () -> Void) {
        let suite = "macsteward.tests.language.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (LanguagePreference(defaults: defaults, domain: suite), { defaults.removePersistentDomain(forName: suite) })
    }

    @Test func defaultsToSystemAndRoundTrips() {
        let (pref, cleanup) = makePreference()
        defer { cleanup() }
        #expect(pref.selected == .system)

        pref.select(.english)
        #expect(pref.selected == .english)
        #expect(pref.defaults.array(forKey: LanguagePreference.key) as? [String] == ["en"])

        pref.select(.simplifiedChinese)
        #expect(pref.selected == .simplifiedChinese)

        pref.select(.system)
        #expect(pref.selected == .system)
        #expect(pref.defaults.persistentDomain(forName: pref.domain)?[LanguagePreference.key] == nil,
                "跟随系统时要删掉 App 自己的设置，而不是写入一份系统语言的拷贝")
    }

    @Test func readsValuesWrittenBySystemSettings() {
        let (pref, cleanup) = makePreference()
        defer { cleanup() }
        // 系统设置里给 App 单独选语言时，写入的是带地区的标识
        pref.defaults.set(["zh-Hans-CN"], forKey: LanguagePreference.key)
        #expect(pref.selected == .simplifiedChinese)
        pref.defaults.set(["en-GB"], forKey: LanguagePreference.key)
        #expect(pref.selected == .english)
        pref.defaults.set(["ja-JP"], forKey: LanguagePreference.key)
        #expect(pref.selected == .system)
    }

    @Test func matchesChineseVariants() {
        #expect(LanguagePreference.match("zh-Hans") == .simplifiedChinese)
        #expect(LanguagePreference.match("zh-CN") == .simplifiedChinese)
        #expect(LanguagePreference.match("zh-Hant-TW") == .system)
        #expect(LanguagePreference.match("zh-HK") == .system)
        #expect(LanguagePreference.match("en") == .english)
    }

    @Test func effectiveLocalizationFollowsChoice() {
        let (pref, cleanup) = makePreference()
        defer { cleanup() }
        #expect(pref.effectiveLocalization(for: .system, systemLanguages: ["zh-Hans-CN", "en-US"]) == "zh-Hans")
        #expect(pref.effectiveLocalization(for: .system, systemLanguages: ["en-US", "zh-Hans-CN"]) == "en")
        #expect(pref.effectiveLocalization(for: .english, systemLanguages: ["zh-Hans-CN"]) == "en")
        #expect(pref.effectiveLocalization(for: .simplifiedChinese, systemLanguages: ["en-US"]) == "zh-Hans")
    }

    @Test func languageNamesAreEndonyms() {
        #expect(AppLanguage.english.title == "English")
        #expect(AppLanguage.simplifiedChinese.title == "简体中文")
    }
}
