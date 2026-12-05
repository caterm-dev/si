import AppKit
import Foundation
import Testing
@testable import SISettings

@MainActor
struct DirectInputShortcutTests {
    @Test func defaultIsASingleShiftTapAndOldCombinationsRemainValid() {
        #expect(DirectInputShortcut.default.isValid)
        #expect(DirectInputShortcut.default.singleModifier == .shift)
        #expect(DirectInputShortcut.default.displayName == "Shift")
        #expect(!DirectInputShortcut.default.matches(keyCode: 56, modifiers: .shift))
        let shortcut = DirectInputShortcut(keyCode: 34,
            modifiers: NSEvent.ModifierFlags([.control, .shift]).rawValue, keyLabel: "I")
        #expect(shortcut.isValid)
        #expect(shortcut.matches(keyCode: 34, modifiers: [.control, .shift]))
        #expect(shortcut.matches(keyCode: 34, modifiers: [.control, .shift, .capsLock]))
        #expect(!shortcut.matches(keyCode: 34, modifiers: [.control]))
        #expect(!shortcut.matches(keyCode: 34, modifiers: [.shift]))
        #expect(!shortcut.matches(keyCode: 34, modifiers: [.control, .shift, .option]))
        #expect(!shortcut.matches(keyCode: 34, modifiers: [.control, .shift, .command]))
        #expect(!shortcut.matches(keyCode: 40, modifiers: [.control, .shift]))
        #expect(!shortcut.matches(keyCode: 30, modifiers: [.control, .option]))
        #expect(shortcut.displayName == "⌃⇧I")
    }

    @Test func customShortcutAndAppTogglePersistWithoutChangingConsentOrLanguages() throws {
        let suite = "SI.ShortcutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = LanguageSettings(defaults: defaults)
        #expect(settings.directInputShortcut == .default)
        settings.directInputShortcut = DirectInputShortcut(keyCode: 40,
            modifiers: NSEvent.ModifierFlags([.control, .shift]).rawValue, keyLabel: "K")
        #expect(!settings.togglePassthrough(for: nil))
        #expect(!settings.togglePassthrough(for: ""))
        let generation = settings.configurationGeneration
        #expect(settings.togglePassthrough(for: "org.example.editor"))
        let restored = LanguageSettings(defaults: defaults)
        #expect(restored.directInputShortcut == settings.directInputShortcut)
        #expect(restored.usesPassthrough(in: "org.example.editor"))
        #expect(!restored.usesPassthrough(in: "org.example.browser"))
        #expect(settings.configurationGeneration == generation + 1)
        #expect(settings.togglePassthrough(for: "org.example.editor"))
        #expect(!LanguageSettings(defaults: defaults).usesPassthrough(in: "org.example.editor"))
        #expect(settings.enabledLanguages == [.english, .simplifiedChinese])
        #expect(!defaults.bool(forKey: "applicationMemory.vocabularyEnabled"))
        #expect(!defaults.bool(forKey: "inputHistory.enabled"))
        settings.directInputShortcut = .default
        #expect(LanguageSettings(defaults: defaults).directInputShortcut == .default)
    }

    @Test func recordingRequiresModifiedPrintableKeyAndRejectsRepeats() throws {
        func event(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags, repeat repeated: Bool = false) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: repeated, keyCode: code))
        }
        #expect(DirectInputShortcut.recording(try event(40, "k", [])) == nil)
        #expect(DirectInputShortcut.recording(try event(40, "K", [.shift])) == nil)
        #expect(DirectInputShortcut.recording(try event(40, "k", [.control], repeat: true)) == nil)
        let shortcut = try #require(DirectInputShortcut.recording(try event(40, "k", [.control, .shift])))
        #expect(shortcut.matches(keyCode: 40, modifiers: [.control, .shift]))
    }

    @Test func modifierChoicesRoundTripAndExistingShortcutsAreNotOverwritten() throws {
        let suite = "SI.ModifierShortcutTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = LanguageSettings(defaults: defaults)
        for code: UInt16 in [59, 62, 58, 61, 55, 54, 56, 60] {
            let shortcut = try #require(DirectInputShortcut.singleModifierShortcut(keyCode: code))
            #expect(shortcut.isValid)
            settings.directInputShortcut = shortcut
            #expect(LanguageSettings(defaults: defaults).directInputShortcut == shortcut)
        }
        #expect(DirectInputShortcut.singleModifierShortcut(keyCode: 57) == nil)
        let old = DirectInputShortcut(keyCode: 34,
            modifiers: NSEvent.ModifierFlags([.control, .shift]).rawValue, keyLabel: "I")
        defaults.set(try JSONEncoder().encode(old), forKey: LanguageSettings.directInputShortcutKey)
        let restored = LanguageSettings(defaults: defaults)
        #expect(restored.directInputShortcut == old)
        let generation = restored.configurationGeneration
        restored.directInputShortcut = .default
        #expect(restored.configurationGeneration > generation)
        #expect(LanguageSettings(defaults: defaults).directInputShortcut == .default)
    }

    @Test func malformedStoredShortcutFallsBackToDefault() throws {
        let suite = "SI.InvalidShortcutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("invalid".utf8), forKey: LanguageSettings.directInputShortcutKey)
        #expect(LanguageSettings(defaults: defaults).directInputShortcut == .default)
        let invalid = DirectInputShortcut(keyCode: 30, modifiers: 0, keyLabel: "]")
        defaults.set(try JSONEncoder().encode(invalid), forKey: LanguageSettings.directInputShortcutKey)
        #expect(LanguageSettings(defaults: defaults).directInputShortcut == .default)
    }
}
