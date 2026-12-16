import Foundation
import Testing
@testable import SISettings
import SICore

@MainActor
struct QuickCommandSettingsTests {
    @Test func configurationPersistsAndInvalidatesCurrentPreview() throws {
        let name = "SI.quickCommands.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = LanguageSettings(defaults: defaults)
        let generation = settings.configurationGeneration
        settings.quickCommands.timeEnabled = false
        #expect(settings.configurationGeneration > generation)
        settings.quickCommands.passwordLength = 32
        settings.quickCommands.passwordLetterCase = .lowercase
        settings.quickCommands.passwordIncludesDigits = false
        settings.quickCommands.passwordIncludesSymbols = false
        settings.quickCommands.dateFormat = .compact
        settings.quickCommands.uuidEnabled = false
        let restored = LanguageSettings(defaults: defaults)
        #expect(restored.quickCommands == settings.quickCommands)
        #expect(restored.quickCommands.command(for: "uuid") == nil)
        #expect(restored.quickCommands.command(for: "time") == nil)
        #expect(restored.quickCommands.command(for: "date") == .date)
        defaults.set(Data("invalid".utf8), forKey: LanguageSettings.quickCommandsKey)
        #expect(LanguageSettings(defaults: defaults).quickCommands == QuickCommandConfiguration())
    }
}
