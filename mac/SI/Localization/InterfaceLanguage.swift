import Foundation

/// Display language is independent of the languages enabled for conversion.
public enum InterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    public static let preferenceKey = "ui.displayLanguage"
    public var id: String { rawValue }

    public static func saved(in defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .system
    }

    public func resolvedIdentifier(in resources: Bundle) -> String {
        self == .system ? (resources.preferredLocalizations.first ?? "en") : rawValue
    }

    public func bundle(in resources: Bundle) -> Bundle {
        let identifier = resolvedIdentifier(in: resources)
        guard let path = resources.path(forResource: identifier, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return resources }
        return bundle
    }
}
