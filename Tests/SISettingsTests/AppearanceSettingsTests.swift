import AppKit
import Testing
import SIAppearance
import SILocalization

@MainActor
struct AppearanceSettingsTests {
    @Test func candidateStylePersistsIndependentlyAndResetRestoresDefaults() throws {
        let name = "SI.CandidateStyleTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "inputHistory.enabled")
        defaults.set("dark", forKey: AppearanceSettings.preferenceKey)
        let settings = AppearanceSettings(defaults: defaults)
        #expect(settings.candidateAppearance == CandidateAppearance())
        var custom = CandidateAppearance()
        custom.fontName = "Menlo-Regular"
        custom.fontSize = 28
        custom.usesCustomColors = true
        custom.background = 0x102030
        custom.text = 0xEFEFEF
        custom.selection = 0xCC6600
        custom.selectionText = 0x010203
        settings.candidateAppearance = custom
        #expect(AppearanceSettings(defaults: defaults).candidateAppearance == custom)
        settings.candidateAppearance.usesCustomColors = false
        #expect(settings.candidateAppearance.background == custom.background)
        settings.candidateAppearance = CandidateAppearance()
        #expect(AppearanceSettings(defaults: defaults).candidateAppearance == CandidateAppearance())
        #expect(settings.appearance == .dark)
        #expect(defaults.bool(forKey: "inputHistory.enabled"))
    }

    @Test func corruptAndOutOfRangeCandidateStyleUsesSafeValues() throws {
        let name = "SI.CandidateStyleValidationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("invalid".utf8), forKey: AppearanceSettings.candidatePreferenceKey)
        let settings = AppearanceSettings(defaults: defaults)
        #expect(settings.candidateAppearance == CandidateAppearance())
        settings.candidateAppearance.fontSize = .nan
        #expect(settings.candidateAppearance.fontSize == 15)
        settings.candidateAppearance.fontSize = 1000
        #expect(settings.candidateAppearance.fontSize == 32)
        settings.candidateAppearance.fontSize = -5
        #expect(settings.candidateAppearance.fontSize == 12)
        settings.candidateAppearance.background = .max
        #expect(settings.candidateAppearance.background == CandidateAppearance().background)
        settings.candidateAppearance.fontName = "SI-Missing-Synthetic-Font"
        #expect(settings.candidateAppearance.font == NSFont.systemFont(ofSize: 12))
        #expect(AppearanceSettings(defaults: defaults).candidateAppearance == settings.candidateAppearance)
        for rgb: UInt32 in [0x000000, 0xFFFFFF, 0x123ABC] {
            #expect(CandidateAppearance.rgb(CandidateAppearance.color(rgb)) == rgb)
        }
    }

    @Test func appearancePersistsAndAppliesImmediatelyWithoutChangingOtherPreferences() throws {
        let name = "SI.AppearanceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let existing: [String: Any] = [
            "languages.english": false, "languages.simplifiedChinese": true,
            "inputHistory.enabled": true, "applicationMemory.vocabularyEnabled": false,
            InterfaceLanguage.preferenceKey: InterfaceLanguage.simplifiedChinese.rawValue,
        ]
        defaults.setPersistentDomain(existing, forName: name)
        var applied: [NSAppearance.Name?] = []
        let settings = AppearanceSettings(defaults: defaults) { applied.append($0?.name) }
        #expect(settings.appearance == .system && applied.isEmpty)
        settings.apply()
        #expect(applied.count == 1 && applied[0] == nil)

        for mode in [InterfaceAppearance.dark, .light, .system] {
            settings.appearance = mode
            #expect(applied.last! == mode.appKitAppearance?.name)
            #expect(AppearanceSettings(defaults: defaults).appearance == mode)
            let count = applied.count
            settings.appearance = mode
            #expect(applied.count == count)
            let remaining = try #require(defaults.persistentDomain(forName: name))
                .filter { $0.key != AppearanceSettings.preferenceKey }
            #expect(NSDictionary(dictionary: remaining).isEqual(to: existing))
        }
        #expect(applied.count == 4)
    }

    @Test func invalidAppearanceFallsBackToSystemAndStoredOverrideAppliesAtStartup() throws {
        let name = "SI.AppearanceStartupTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("unsupported", forKey: AppearanceSettings.preferenceKey)
        #expect(AppearanceSettings(defaults: defaults).appearance == .system)
        defaults.set(InterfaceAppearance.dark.rawValue, forKey: AppearanceSettings.preferenceKey)
        var applied: NSAppearance?
        let settings = AppearanceSettings(defaults: defaults) { applied = $0 }
        settings.apply()
        #expect(applied?.name == .darkAqua)
        settings.appearance = .system
        #expect(applied == nil)
    }
}
