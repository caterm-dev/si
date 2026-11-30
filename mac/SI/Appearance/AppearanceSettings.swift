import AppKit
import Observation

@MainActor
@Observable
public final class AppearanceSettings {
    public static let shared = AppearanceSettings { NSApplication.shared.appearance = $0 }
    public static let preferenceKey = "ui.appearance"
    public static let didChange = Notification.Name("SIInterfaceAppearanceDidChange")

    public var appearance: InterfaceAppearance {
        didSet {
            guard appearance != oldValue else { return }
            defaults.set(appearance.rawValue, forKey: Self.preferenceKey)
            apply()
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    private let defaults: UserDefaults
    private let applyAppearance: (NSAppearance?) -> Void

    public init(defaults: UserDefaults = .standard, applyAppearance: @escaping (NSAppearance?) -> Void = { _ in }) {
        self.defaults = defaults
        self.applyAppearance = applyAppearance
        appearance = InterfaceAppearance(rawValue: defaults.string(forKey: Self.preferenceKey) ?? "") ?? .system
    }

    public func apply() {
        // nil removes SI's override and lets AppKit track system appearance changes.
        applyAppearance(appearance.appKitAppearance)
    }
}
