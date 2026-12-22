import Foundation

enum KeyboardLanguage: String, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var identifier: String {
        self == .system ? (Bundle.main.preferredLocalizations.first ?? "en") : rawValue
    }

    var locale: Locale { Locale(identifier: identifier) }
}
