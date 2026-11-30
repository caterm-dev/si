import Foundation
import Observation

@MainActor
@Observable
public final class InterfaceLanguageSettings {
    public static let shared = InterfaceLanguageSettings()
    public static let didChange = Notification.Name("SIInterfaceLanguageDidChange")

    public var language: InterfaceLanguage {
        didSet {
            guard language != oldValue else { return }
            defaults.set(language.rawValue, forKey: InterfaceLanguage.preferenceKey)
            bundle = language.bundle(in: resources)
            locale = Locale(identifier: language.resolvedIdentifier(in: resources))
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    public private(set) var bundle: Bundle
    public private(set) var locale: Locale

    private let defaults: UserDefaults
    private let resources: Bundle

    public init(defaults: UserDefaults = .standard, resources: Bundle = L10n.bundle) {
        self.defaults = defaults
        self.resources = resources
        let language = InterfaceLanguage.saved(in: defaults)
        self.language = language
        bundle = language.bundle(in: resources)
        locale = Locale(identifier: language.resolvedIdentifier(in: resources))
    }
}
