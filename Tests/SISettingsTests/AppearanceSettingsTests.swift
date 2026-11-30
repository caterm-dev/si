import AppKit
import Testing
import SIAppearance
import SILocalization

@MainActor
struct AppearanceSettingsTests {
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
