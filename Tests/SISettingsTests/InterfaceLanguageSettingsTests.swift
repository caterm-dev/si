import Foundation
import Testing
import SILocalization
@testable import SISettings

@MainActor
struct InterfaceLanguageSettingsTests {
    @Test func displayLanguageDefaultsToSystemAndPersistsIndependently() throws {
        let name = "SI.InterfaceLanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: LanguageSettings.englishKey)
        defaults.set(true, forKey: LanguageSettings.chineseKey)
        defaults.set(true, forKey: "inputHistory.enabled")
        defaults.set(false, forKey: "applicationMemory.vocabularyEnabled")
        let languages = LanguageSettings(defaults: defaults)
        let generation = languages.configurationGeneration
        let settings = InterfaceLanguageSettings(defaults: defaults, appliedLanguage: .system)
        #expect(settings.language == .system)
        #expect(!settings.requiresRestart)

        for language in [InterfaceLanguage.simplifiedChinese, .english, .system] {
            settings.language = language
            let reopened = InterfaceLanguageSettings(defaults: defaults, appliedLanguage: .system)
            #expect(reopened.language == language)
            #expect(reopened.requiresRestart == (language != .system))
            #expect(!defaults.bool(forKey: LanguageSettings.englishKey))
            #expect(defaults.bool(forKey: LanguageSettings.chineseKey))
            #expect(defaults.bool(forKey: "inputHistory.enabled"))
            #expect(!defaults.bool(forKey: "applicationMemory.vocabularyEnabled"))
            #expect(languages.configurationGeneration == generation)
        }
    }

    @Test func restartNoticeTracksTheAppliedChoiceAndUnknownValuesFollowSystem() throws {
        let name = "SI.InterfaceLanguageRestartTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("unsupported-language", forKey: InterfaceLanguage.preferenceKey)
        #expect(InterfaceLanguageSettings(defaults: defaults, appliedLanguage: .system).language == .system)

        defaults.set(InterfaceLanguage.english.rawValue, forKey: InterfaceLanguage.preferenceKey)
        let settings = InterfaceLanguageSettings(defaults: defaults, appliedLanguage: .english)
        #expect(!settings.requiresRestart)
        settings.language = .simplifiedChinese
        #expect(settings.requiresRestart)
        settings.language = .english
        #expect(!settings.requiresRestart)
        settings.language = .system
        #expect(settings.requiresRestart)
    }
}
