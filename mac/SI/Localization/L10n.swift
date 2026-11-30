import Foundation

/// Observable UI localization, independent of enabled input languages and composition state.
@MainActor
public enum L10n {
    public static let bundle: Bundle = {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }()

    public static var interfaceLanguage: InterfaceLanguage { InterfaceLanguageSettings.shared.language }
    public static var interfaceBundle: Bundle { InterfaceLanguageSettings.shared.bundle }
    public static var locale: Locale { InterfaceLanguageSettings.shared.locale }

    public static func text(_ key: String, bundle: Bundle = L10n.interfaceBundle) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, _ arguments: CVarArg..., bundle: Bundle = L10n.interfaceBundle) -> String {
        String(format: text(key, bundle: bundle), locale: Locale.current, arguments: arguments)
    }
}
