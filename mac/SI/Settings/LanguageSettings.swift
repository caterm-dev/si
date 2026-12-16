import Observation
import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

@MainActor
@Observable
final class LanguageSettings {
    static let shared = LanguageSettings(defaults: SettingsDefaults.shared, prepareRankingModel: {
        CandidateEngine.prepareRankingModel(enabled: $0)
    })
    static let punctuationKey = "typing.punctuationBehavior"
    static let punctuationConfigurationKey = "typing.punctuationConfiguration.v1"
    static let quickCommandsKey = "typing.quickCommands.v1"
    static let wordEditingKey = "typing.tabWordEditing"
    static let pinyinCorrectionKey = "typing.pinyinCorrection"
    // Preserve saved on/off choices from the former Local model ranking label.
    static let localModelRankingKey = "typing.localModelRanking"
    static let passthroughApplicationsKey = "typing.passthroughApplications"
    static let directInputShortcutKey = "typing.directInputShortcut"
    static let rememberControlInputKey = "typing.rememberControlDirectInput"
    static let controlInputKeysKey = "typing.controlDirectInputKeys.v1"
    static let controlInputDidChange = Notification.Name("SI.controlInputDidChange")
    static let maximumControlInputRecords = 1_000
    var rememberControlInput: Bool {
        didSet {
            guard rememberControlInput != oldValue else { return }
            defaults.set(rememberControlInput, forKey: Self.rememberControlInputKey)
            controlInputGeneration &+= 1
            configurationGeneration &+= 1
            directInputShortcutGeneration &+= 1
            NotificationCenter.default.post(name: Self.controlInputDidChange, object: self)
        }
    }
    private(set) var controlInputKeys: [String]
    private(set) var controlInputGeneration: UInt64 = 0

    func usesControlPassthrough(key: String?) -> Bool {
        rememberControlInput && key.map { controlInputKeys.contains($0) } == true
    }

    func setControlPassthrough(_ enabled: Bool, key: String) {
        guard rememberControlInput, ControlInputIdentity.isValidKey(key) else { return }
        controlInputKeys.removeAll { $0 == key }
        if enabled { controlInputKeys.append(key) }
        if controlInputKeys.count > Self.maximumControlInputRecords {
            controlInputKeys.removeFirst(controlInputKeys.count - Self.maximumControlInputRecords)
        }
        defaults.set(controlInputKeys, forKey: Self.controlInputKeysKey)
        controlInputGeneration &+= 1
        configurationGeneration &+= 1
    }

    func clearControlInput() {
        controlInputKeys.removeAll()
        defaults.removeObject(forKey: Self.controlInputKeysKey)
        controlInputGeneration &+= 1
        configurationGeneration &+= 1
        directInputShortcutGeneration &+= 1
        NotificationCenter.default.post(name: Self.controlInputDidChange, object: self)
    }

    /// Transient focus changes invalidate pending conversion/context without writing preferences.
    func controlInputContextDidChange() { configurationGeneration &+= 1 }
    var directInputShortcut: DirectInputShortcut {
        didSet {
            guard directInputShortcut != oldValue else { return }
            configurationGeneration &+= 1
            directInputShortcutGeneration &+= 1
            if let data = try? JSONEncoder().encode(directInputShortcut) {
                defaults.set(data, forKey: Self.directInputShortcutKey)
            }
        }
    }

    /// A shortcut can toggle the same persistent rule used by the application manager.
    @discardableResult
    func togglePassthrough(for applicationID: String?) -> Bool {
        guard let applicationID, !applicationID.isEmpty else { return false }
        setPassthrough(!usesPassthrough(in: applicationID), for: applicationID)
        return true
    }

    private(set) var configurationGeneration: UInt64 = 0
    // Background recognition and saved-area updates must not cancel a modifier tap.
    private(set) var directInputShortcutGeneration: UInt64 = 0
    private(set) var passthroughApplications: Set<String>

    func usesPassthrough(in applicationID: String?) -> Bool {
        applicationID.map { passthroughApplications.contains($0) } ?? false
    }

    func setPassthrough(_ enabled: Bool, for applicationID: String) {
        guard !applicationID.isEmpty, usesPassthrough(in: applicationID) != enabled else { return }
        if enabled { passthroughApplications.insert(applicationID) }
        else { passthroughApplications.remove(applicationID) }
        defaults.set(passthroughApplications.sorted(), forKey: Self.passthroughApplicationsKey)
        configurationGeneration &+= 1
        directInputShortcutGeneration &+= 1
    }

    var quickCommands: QuickCommandConfiguration {
        didSet {
            guard quickCommands != oldValue else { return }
            if let data = try? JSONEncoder().encode(quickCommands) {
                defaults.set(data, forKey: Self.quickCommandsKey)
            }
            configurationGeneration &+= 1
        }
    }

    var wordEditingEnabled: Bool {
        didSet {
            defaults.set(wordEditingEnabled, forKey: Self.wordEditingKey)
            if oldValue != wordEditingEnabled { configurationGeneration &+= 1 }
        }
    }

    var pinyinCorrectionEnabled: Bool {
        didSet {
            defaults.set(pinyinCorrectionEnabled ? 1 : 0, forKey: Self.pinyinCorrectionKey)
            if oldValue != pinyinCorrectionEnabled { configurationGeneration &+= 1 }
        }
    }

    var aiRankingEnabled: Bool {
        didSet {
            defaults.set(aiRankingEnabled, forKey: Self.localModelRankingKey)
            if oldValue != aiRankingEnabled {
                configurationGeneration &+= 1
                prepareRankingModel()
            }
        }
    }

    var punctuationConfiguration: PunctuationConfiguration {
        didSet {
            guard punctuationConfiguration != oldValue else { return }
            if let data = try? JSONEncoder().encode(punctuationConfiguration) {
                defaults.set(data, forKey: Self.punctuationConfigurationKey)
            }
            configurationGeneration &+= 1
        }
    }

    var punctuationBehavior: PunctuationBehavior {
        didSet {
            defaults.set(punctuationBehavior.rawValue, forKey: Self.punctuationKey)
            if oldValue != punctuationBehavior { configurationGeneration &+= 1 }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let updateRankingModel: (Bool) -> Void

    var enabledLanguages: Set<InputLanguage> {
        [.english, .simplifiedChinese]
    }

    func prepareRankingModel() {
        updateRankingModel(aiRankingEnabled)
    }

    init(defaults: UserDefaults = .standard, prepareRankingModel: @escaping (Bool) -> Void = { _ in }) {
        self.defaults = defaults
        quickCommands = defaults.data(forKey: Self.quickCommandsKey)
            .flatMap { try? JSONDecoder().decode(QuickCommandConfiguration.self, from: $0) }
            ?? QuickCommandConfiguration()
        punctuationConfiguration = defaults.data(forKey: Self.punctuationConfigurationKey)
            .flatMap { try? JSONDecoder().decode(PunctuationConfiguration.self, from: $0) }
            ?? PunctuationConfiguration()
        updateRankingModel = prepareRankingModel
        rememberControlInput = defaults.bool(forKey: Self.rememberControlInputKey)
        var seenControlKeys = Set<String>()
        controlInputKeys = (defaults.stringArray(forKey: Self.controlInputKeysKey) ?? []).reversed()
            .filter { ControlInputIdentity.isValidKey($0) && seenControlKeys.insert($0).inserted }
            .prefix(Self.maximumControlInputRecords).reversed()
        if let data = defaults.data(forKey: Self.directInputShortcutKey),
           let shortcut = try? JSONDecoder().decode(DirectInputShortcut.self, from: data), shortcut.isValid {
            directInputShortcut = shortcut
        } else {
            directInputShortcut = .default
        }
        passthroughApplications = Set((defaults.stringArray(forKey: Self.passthroughApplicationsKey) ?? [])
            .filter { !$0.isEmpty })
        defaults.register(defaults: [
            Self.pinyinCorrectionKey: 1,
            Self.wordEditingKey: true,
            Self.localModelRankingKey: true,
        ])
        for key in ["typing.aiComparison", "typing.aiContext", "typing.aiWeight",
                    "development.kenLMRanking", "development.fullCoverageFirst", "typing.automaticConfirmation",
                    "typing.punctuationCandidates", "typing.useLargeModel"] {
            defaults.removeObject(forKey: key)
        }
        // Both legacy enabled modes map to the single switch.
        wordEditingEnabled = defaults.bool(forKey: Self.wordEditingKey)
        let savedCorrection = defaults.integer(forKey: Self.pinyinCorrectionKey)
        pinyinCorrectionEnabled = savedCorrection == 1 || savedCorrection == 2
        aiRankingEnabled = defaults.bool(forKey: Self.localModelRankingKey)
        if let saved = defaults.string(forKey: Self.punctuationKey) {
            punctuationBehavior = PunctuationBehavior(rawValue: saved) ?? .smart
        } else {
            punctuationBehavior = .smart
        }
    }
}
