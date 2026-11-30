import Foundation
import Observation
#if SWIFT_PACKAGE
import SILocalization
#endif

@MainActor
@Observable
final class InterfaceLanguageSettings {
    static let shared = InterfaceLanguageSettings()

    var language: InterfaceLanguage {
        didSet { defaults.set(language.rawValue, forKey: InterfaceLanguage.preferenceKey) }
    }

    var requiresRestart: Bool { language != appliedLanguage }

    private let defaults: UserDefaults
    private let appliedLanguage: InterfaceLanguage

    init(defaults: UserDefaults = .standard, appliedLanguage: InterfaceLanguage = L10n.interfaceLanguage) {
        self.defaults = defaults
        self.appliedLanguage = appliedLanguage
        language = InterfaceLanguage.saved(in: defaults)
    }
}
