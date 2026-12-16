import Foundation
import Testing
import SICore
@testable import SISettings

@MainActor
struct LanguageSettingsTests {
    @Test func tabEditingDefaultsOnAndPersistsWithoutChangingPunctuation() throws {
        let name = "SI.WordEditingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.wordEditingEnabled)
        settings.punctuationBehavior = .asTyped
        let generation = settings.configurationGeneration
        settings.wordEditingEnabled = false
        #expect(settings.configurationGeneration == generation + 1)
        let restored = LanguageSettings(defaults: defaults)
        #expect(!restored.wordEditingEnabled && restored.punctuationBehavior == .asTyped)
    }

    @Test func modelPreparationStartsExplicitlyAndFollowsOnlyRankingSettings() throws {
        let name = "SI.ModelPreparationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: LanguageSettings.localModelRankingKey)
        var requests: [Bool] = []
        let settings = LanguageSettings(defaults: defaults, prepareRankingModel: { requests.append($0) })
        #expect(requests.isEmpty)
        settings.prepareRankingModel() // Startup, after the base resources and server are ready.
        #expect(requests == [false])
        settings.aiRankingEnabled = true
        settings.aiRankingEnabled = true
        settings.pinyinCorrectionEnabled = false
        #expect(requests == [false, true])
        settings.aiRankingEnabled = false
        #expect(requests == [false, true, false])
    }

    @Test func aiRankingDefaultsOnAndPreservesSavedChoiceIndependentlyOfPinyinCorrection() throws {
        let name = "SI.AIRankingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.aiRankingEnabled)
        settings.pinyinCorrectionEnabled = false
        #expect(LanguageSettings(defaults: defaults).aiRankingEnabled)

        let generation = settings.configurationGeneration
        settings.aiRankingEnabled = false
        let restored = LanguageSettings(defaults: defaults)
        #expect(!restored.aiRankingEnabled && !restored.pinyinCorrectionEnabled)
        #expect(settings.configurationGeneration == generation + 1)
        settings.aiRankingEnabled = true
        #expect(LanguageSettings(defaults: defaults).aiRankingEnabled)
        #expect(settings.configurationGeneration == generation + 2)
    }

    @Test(arguments: [false, true], [false, true])
    func retiredModelSelectionIsRemovedWithoutChangingRankingChoice(large: Bool, enabled: Bool) throws {
        let name = "SI.RetiredModelSelectionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(large, forKey: "typing.useLargeModel")
        defaults.set(enabled, forKey: LanguageSettings.localModelRankingKey)
        for _ in 0..<2 {
            let settings = LanguageSettings(defaults: defaults)
            #expect(settings.aiRankingEnabled == enabled)
            #expect(defaults.object(forKey: "typing.useLargeModel") == nil)
        }
    }

    @Test func pinyinCorrectionSettingPersistsAndDefaultsOn() throws {
        let name = "SI.PinyinCorrectionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.pinyinCorrectionEnabled)
        let generation = settings.configurationGeneration
        settings.pinyinCorrectionEnabled = false
        #expect(settings.configurationGeneration == generation + 1)
        #expect(!LanguageSettings(defaults: defaults).pinyinCorrectionEnabled)
        settings.pinyinCorrectionEnabled = true
        #expect(settings.configurationGeneration == generation + 2)
        #expect(LanguageSettings(defaults: defaults).pinyinCorrectionEnabled)
    }

    @Test(arguments: [0, 1, 2, 256])
    func pinyinCorrectionReadsLegacyPreferences(value: Int) throws {
        let name = "SI.LegacyPinyinCorrectionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(value, forKey: LanguageSettings.pinyinCorrectionKey)
        #expect(LanguageSettings(defaults: defaults).pinyinCorrectionEnabled == (value == 1 || value == 2))
    }

    @Test(arguments: [false, true], [false, true])
    func bothLanguagesRemainEnabledRegardlessOfLegacyPreferences(english: Bool, chinese: Bool) throws {
        let name = "SI.FixedLanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(english, forKey: "languages.english")
        defaults.set(chinese, forKey: "languages.simplifiedChinese")
        defaults.set(["com.example.Terminal"], forKey: LanguageSettings.passthroughApplicationsKey)
        for consent in [false, true] {
            defaults.set(consent, forKey: "applicationMemory.vocabularyEnabled")
            for _ in 0..<2 {
                let settings = LanguageSettings(defaults: defaults)
                #expect(settings.enabledLanguages == [.english, .simplifiedChinese])
                #expect(settings.usesPassthrough(in: "com.example.Terminal"))
                #expect(defaults.bool(forKey: "applicationMemory.vocabularyEnabled") == consent)
            }
        }
    }

    @Test func retiredAIPreferencesAreRemovedWithoutChangingLanguagesDirectInputOrConsent() throws {
        for enabled in [false, true] {
            let name = "SI.RetiredAISettingsTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(enabled, forKey: "typing.aiComparison")
            defaults.set(enabled, forKey: "typing.aiContext")
            defaults.set(0.4, forKey: "typing.aiWeight")
            defaults.set(false, forKey: "languages.english")
            defaults.set(true, forKey: "languages.simplifiedChinese")
            defaults.set(["com.example.Terminal"], forKey: LanguageSettings.passthroughApplicationsKey)
            defaults.set(enabled, forKey: "applicationMemory.vocabularyEnabled")

            for _ in 0..<2 {
                let settings = LanguageSettings(defaults: defaults)
                for key in ["typing.aiComparison", "typing.aiContext", "typing.aiWeight"] {
                    #expect(defaults.object(forKey: key) == nil)
                }
                #expect(settings.enabledLanguages == [.english, .simplifiedChinese])
                #expect(settings.usesPassthrough(in: "com.example.Terminal"))
                #expect(defaults.bool(forKey: "applicationMemory.vocabularyEnabled") == enabled)
            }
        }
    }

    @Test func directInputIsOptInPerApplicationAndSurvivesRestart() throws {
        let name = "SI.DirectInputSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = LanguageSettings(defaults: defaults)
        let terminal = "com.example.Terminal"
        let browser = "com.example.Browser"
        #expect(settings.passthroughApplications.isEmpty)
        #expect(!settings.usesPassthrough(in: nil))
        #expect(!settings.usesPassthrough(in: terminal))
        settings.setPassthrough(true, for: terminal)
        #expect(settings.usesPassthrough(in: terminal))
        #expect(!settings.usesPassthrough(in: browser))
        #expect(settings.enabledLanguages == [.english, .simplifiedChinese])
        let restarted = LanguageSettings(defaults: defaults)
        #expect(restarted.usesPassthrough(in: terminal))
        #expect(!restarted.usesPassthrough(in: browser))
        settings.setPassthrough(false, for: terminal)
        #expect(!LanguageSettings(defaults: defaults).usesPassthrough(in: terminal))
        let appMemory = ApplicationMemorySettings(defaults: defaults, isPreview: true)
        #expect(!appMemory.vocabularyEnabled)
    }

    @Test func directInputChangesInvalidateConfigurationWhileKeepingBothLanguages() throws {
        let name = "SI.DirectInputGenerationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = LanguageSettings(defaults: defaults)
        let generation = settings.configurationGeneration
        settings.setPassthrough(true, for: "com.example.Terminal")
        settings.setPassthrough(true, for: "com.example.Terminal")
        settings.setPassthrough(true, for: "")
        #expect(settings.configurationGeneration == generation + 1)
        settings.setPassthrough(false, for: "com.example.Terminal")
        #expect(settings.configurationGeneration == generation + 2)
        #expect(settings.enabledLanguages == [.english, .simplifiedChinese])
        #expect(settings.passthroughApplications.isEmpty)
    }

    @Test(arguments: [false, true])
    func retiredPunctuationCandidatesAreRemovedWithoutChangingSavedPolicyOrConsent(enabled: Bool) throws {
        let name = "SI.PunctuationCandidateSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(enabled, forKey: "typing.punctuationCandidates")
        defaults.set("asTyped", forKey: LanguageSettings.punctuationKey)
        defaults.set(enabled, forKey: "applicationMemory.vocabularyEnabled")
        for _ in 0..<2 {
            let settings = LanguageSettings(defaults: defaults)
            #expect(defaults.object(forKey: "typing.punctuationCandidates") == nil)
            #expect(settings.punctuationBehavior == .asTyped)
            #expect(settings.enabledLanguages == [.english, .simplifiedChinese])
            #expect(defaults.bool(forKey: "applicationMemory.vocabularyEnabled") == enabled)
        }
    }

    @Test func retiredAutomaticConfirmationPreferenceIsRemovedWithoutChangingConsent() throws {
        let name = "SI.RetiredPrefixTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "typing.automaticConfirmation")
        defaults.set(false, forKey: "languages.simplifiedChinese")
        defaults.set(true, forKey: "languages.english")
        let settings = LanguageSettings(defaults: defaults)
        #expect(defaults.object(forKey: "typing.automaticConfirmation") == nil)
        #expect(settings.enabledLanguages == [.english, .simplifiedChinese])
        let appMemory = ApplicationMemorySettings(defaults: defaults, isPreview: true)
        #expect(!appMemory.vocabularyEnabled)
    }

    @Test func punctuationChoicePersistsWithBothLanguagesEnabled() throws {
        let name = "SI.LanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.punctuationBehavior == .smart)
        settings.punctuationBehavior = .confirmCandidate
        let restarted = LanguageSettings(defaults: defaults)
        #expect(restarted.punctuationBehavior == .confirmCandidate)
        #expect(restarted.enabledLanguages == [.english, .simplifiedChinese])
        defaults.set("unknown-future-value", forKey: LanguageSettings.punctuationKey)
        #expect(LanguageSettings(defaults: defaults).punctuationBehavior == .smart)
    }
}
