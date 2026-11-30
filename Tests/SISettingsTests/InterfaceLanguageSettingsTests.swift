import Foundation
import Testing
import Observation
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
        let settings = InterfaceLanguageSettings(defaults: defaults)
        #expect(settings.language == .system)

        for language in [InterfaceLanguage.simplifiedChinese, .english, .system] {
            settings.language = language
            let reopened = InterfaceLanguageSettings(defaults: defaults)
            #expect(reopened.language == language)
            #expect(reopened.locale.identifier == language.resolvedIdentifier(in: L10n.bundle))
            #expect(!defaults.bool(forKey: LanguageSettings.englishKey))
            #expect(defaults.bool(forKey: LanguageSettings.chineseKey))
            #expect(defaults.bool(forKey: "inputHistory.enabled"))
            #expect(!defaults.bool(forKey: "applicationMemory.vocabularyEnabled"))
            #expect(languages.configurationGeneration == generation)
        }
    }

    @Test func selectionUpdatesBundleAndLocaleWithoutRecreatingSettings() async throws {
        let name = "SI.InterfaceLanguageLiveTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("unsupported-language", forKey: InterfaceLanguage.preferenceKey)
        let settings = InterfaceLanguageSettings(defaults: defaults)
        #expect(settings.language == .system)

        await confirmation("Localization invalidates existing views", expectedCount: 3) { changed in
            for language in [InterfaceLanguage.simplifiedChinese, .english, .system] {
                withObservationTracking {
                    _ = settings.language
                    _ = settings.bundle
                    _ = settings.locale
                } onChange: {
                    changed()
                }
                settings.language = language
                let expected = language == .system ? L10n.bundle.preferredLocalizations.first : language.rawValue
                #expect(settings.locale.identifier == expected)
                let bundle = language.bundle(in: L10n.bundle)
                #expect(L10n.text("Display language", bundle: settings.bundle) == L10n.text("Display language", bundle: bundle))
            }
        }
    }
}
