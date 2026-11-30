import Foundation

/// UI resources use a process-lifetime language, independently of enabled input languages.
public enum L10n {
    public static let bundle: Bundle = {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }()

    // Snapshot once: AppKit and SwiftUI change language together on the next normal launch.
    public static let interfaceLanguage = InterfaceLanguage.saved(in: .standard)
    public static let interfaceBundle = interfaceLanguage.bundle(in: bundle)
    public static let locale = Locale(identifier: interfaceLanguage.resolvedIdentifier(in: bundle))

    public static func text(_ key: String, bundle: Bundle = L10n.interfaceBundle) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, _ arguments: CVarArg..., bundle: Bundle = L10n.interfaceBundle) -> String {
        String(format: text(key, bundle: bundle), locale: Locale.current, arguments: arguments)
    }
}
