import Foundation
import Testing
@testable import SISettings

@MainActor
struct ControlInputSettingsTests {
    @Test func memoryIsIndependentOptInAndClearKeepsAppRulesAndConsent() throws {
        let suite = "SI.ControlInputTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = LanguageSettings(defaults: defaults)
        let key = "v1:" + String(repeating: "a", count: 64)
        #expect(!settings.rememberControlInput)
        settings.setPassthrough(true, for: "org.example.terminal")
        settings.setControlPassthrough(true, key: key)
        #expect(settings.controlInputKeys.isEmpty)
        settings.rememberControlInput = true
        settings.setControlPassthrough(true, key: key)
        let restored = LanguageSettings(defaults: defaults)
        #expect(restored.rememberControlInput && restored.usesControlPassthrough(key: key))
        #expect(restored.usesPassthrough(in: "org.example.terminal"))
        settings.rememberControlInput = false
        #expect(!settings.usesControlPassthrough(key: key))
        #expect(settings.controlInputKeys == [key])
        settings.rememberControlInput = true
        settings.setControlPassthrough(false, key: key)
        #expect(!LanguageSettings(defaults: defaults).usesControlPassthrough(key: key))
        settings.setControlPassthrough(true, key: key)
        let epoch = settings.controlInputGeneration
        settings.clearControlInput()
        #expect(settings.controlInputGeneration > epoch)
        #expect(LanguageSettings(defaults: defaults).controlInputKeys.isEmpty)
        #expect(settings.usesPassthrough(in: "org.example.terminal"))
        #expect(!defaults.bool(forKey: "inputHistory.enabled"))
        #expect(!defaults.bool(forKey: "applicationMemory.vocabularyEnabled"))
        #expect(settings.enabledLanguages.count == 2)
    }

    @Test func recordsAreBoundedAndInvalidStoredKeysAreIgnored() throws {
        let suite = "SI.ControlInputCapacityTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func key(_ i: Int) -> String { "v1:" + String(format: "%064x", i) }
        defaults.set(["invalid", key(0), key(0)], forKey: LanguageSettings.controlInputKeysKey)
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.controlInputKeys == [key(0)])
        settings.rememberControlInput = true
        for i in 1...LanguageSettings.maximumControlInputRecords { settings.setControlPassthrough(true, key: key(i)) }
        #expect(settings.controlInputKeys.count == LanguageSettings.maximumControlInputRecords)
        #expect(!settings.usesControlPassthrough(key: key(0)))
        #expect(settings.usesControlPassthrough(key: key(1)))
        settings.setControlPassthrough(true, key: key(1))
        settings.setControlPassthrough(true, key: key(LanguageSettings.maximumControlInputRecords + 1))
        #expect(settings.usesControlPassthrough(key: key(1)))
        #expect(!settings.usesControlPassthrough(key: key(2)))
    }
}
