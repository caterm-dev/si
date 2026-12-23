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
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.punctuationConfiguration == PunctuationConfiguration())
        let generation = settings.configurationGeneration
        settings.punctuationConfiguration.defaultStyle = .chinese
        settings.punctuationConfiguration.overrides[.slash] = .english
        settings.punctuationConfiguration.overrides[.period] = .english
        settings.punctuationConfiguration.overrides[.period] = nil
        #expect(settings.configurationGeneration == generation + 4)
        settings.punctuationConfiguration.defaultStyle = .chinese
        #expect(settings.configurationGeneration == generation + 4)

        let restored = LanguageSettings(defaults: defaults)
        #expect(restored.punctuationConfiguration == settings.punctuationConfiguration)
        #expect(restored.punctuationConfiguration.style(for: "/") == .english)
        #expect(restored.punctuationConfiguration.style(for: ".") == .chinese)
        #expect(restored.punctuationBehavior == .asTyped)
        #expect(restored.enabledLanguages == [.english, .simplifiedChinese])
        #expect(!defaults.bool(forKey: "applicationMemory.vocabularyEnabled"))

        settings.punctuationConfiguration = PunctuationConfiguration()
        #expect(LanguageSettings(defaults: defaults).punctuationConfiguration == PunctuationConfiguration())
    }

    @Test func previousExplicitStylesSurviveUntilRestoreDefaults() throws {
        let name = "SI.SavedPunctuationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let previous = PunctuationConfiguration(defaultStyle: .english, overrides: [.comma: .chinese, .period: .chinese])
        defaults.set(try JSONEncoder().encode(previous), forKey: LanguageSettings.punctuationConfigurationKey)
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.punctuationConfiguration == previous)
        settings.punctuationConfiguration = PunctuationConfiguration()
        let restored = LanguageSettings(defaults: defaults)
        #expect(restored.punctuationConfiguration.defaultStyle == .smart)
        #expect(restored.punctuationConfiguration.overrides.isEmpty)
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
