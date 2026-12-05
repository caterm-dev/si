import Foundation
import Testing
import SICore
@testable import SISettings

@MainActor
struct PunctuationSettingsTests {
    @Test func defaultsAndOverridesPersistWithoutChangingCompositionPolicyOrConsent() throws {
        let name = "SI.PunctuationSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(PunctuationBehavior.asTyped.rawValue, forKey: LanguageSettings.punctuationKey)
        defaults.set(false, forKey: "applicationMemory.vocabularyEnabled")
        defaults.set(false, forKey: "inputHistory.enabled")
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.punctuationConfiguration == PunctuationConfiguration())
        let generation = settings.configurationGeneration
        settings.punctuationConfiguration.defaultStyle = .chinese
        settings.punctuationConfiguration.overrides[.slash] = .english
        settings.punctuationConfiguration.overrides[.period] = nil
        #expect(settings.configurationGeneration == generation + 3)
        settings.punctuationConfiguration.defaultStyle = .chinese
        #expect(settings.configurationGeneration == generation + 3)

        let restored = LanguageSettings(defaults: defaults)
        #expect(restored.punctuationConfiguration == settings.punctuationConfiguration)
        #expect(restored.punctuationConfiguration.style(for: "/") == .english)
        #expect(restored.punctuationConfiguration.style(for: ".") == .chinese)
        #expect(restored.punctuationBehavior == .asTyped)
        #expect(restored.enabledLanguages == [.english, .simplifiedChinese])
        #expect(!defaults.bool(forKey: "applicationMemory.vocabularyEnabled"))
        #expect(!defaults.bool(forKey: "inputHistory.enabled"))

        settings.punctuationConfiguration = PunctuationConfiguration()
        #expect(LanguageSettings(defaults: defaults).punctuationConfiguration == PunctuationConfiguration())
    }

    @Test func invalidSavedConfigurationFallsBackToProductDefaults() throws {
        let name = "SI.InvalidPunctuationSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for data in [Data("invalid".utf8), Data(#"{"defaultStyle":"unknown","overrides":[]}"#.utf8)] {
            defaults.set(data, forKey: LanguageSettings.punctuationConfigurationKey)
            #expect(LanguageSettings(defaults: defaults).punctuationConfiguration == PunctuationConfiguration())
        }
    }
}
