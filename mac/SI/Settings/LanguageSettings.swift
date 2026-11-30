import Observation
import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

@MainActor
@Observable
final class LanguageSettings {
    static let shared = LanguageSettings(defaults: SettingsDefaults.shared, prepareRankingModel: {
        CandidateEngine.prepareRankingModel(enabled: $0, useLargeModel: $1)
    })
    static let englishKey = "languages.english"
    static let chineseKey = "languages.simplifiedChinese"
    static let punctuationKey = "typing.punctuationBehavior"
    static let punctuationCandidatesKey = "typing.punctuationCandidates"
    static let pinyinCorrectionKey = "typing.pinyinCorrection"
    static let largeModelKey = "typing.useLargeModel"
    static let localModelRankingKey = "typing.localModelRanking"
    static let passthroughApplicationsKey = "typing.passthroughApplications"
    static let directInputShortcutKey = "typing.directInputShortcut"
    var directInputShortcut: DirectInputShortcut {
        didSet {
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
    }

    var pinyinCorrectionEnabled: Bool {
        didSet {
            defaults.set(pinyinCorrectionEnabled ? 1 : 0, forKey: Self.pinyinCorrectionKey)
            if oldValue != pinyinCorrectionEnabled { configurationGeneration &+= 1 }
        }
    }

    var useLargeModel: Bool {
        didSet {
            defaults.set(useLargeModel, forKey: Self.largeModelKey)
            if oldValue != useLargeModel {
                configurationGeneration &+= 1
                prepareRankingModel()
            }
        }
    }

    var localModelRankingEnabled: Bool {
        didSet {
            defaults.set(localModelRankingEnabled, forKey: Self.localModelRankingKey)
            if oldValue != localModelRankingEnabled {
                configurationGeneration &+= 1
                prepareRankingModel()
            }
        }
    }

    var punctuationCandidatesEnabled: Bool {
        didSet {
            defaults.set(punctuationCandidatesEnabled, forKey: Self.punctuationCandidatesKey)
            if oldValue != punctuationCandidatesEnabled { configurationGeneration &+= 1 }
        }
    }

    var punctuationBehavior: PunctuationBehavior {
        didSet {
            defaults.set(punctuationBehavior.rawValue, forKey: Self.punctuationKey)
            if oldValue != punctuationBehavior { configurationGeneration &+= 1 }
        }
    }

    var englishEnabled: Bool {
        didSet {
            defaults.set(englishEnabled, forKey: Self.englishKey)
            if oldValue != englishEnabled { configurationGeneration &+= 1 }
        }
    }
    var chineseEnabled: Bool {
        didSet {
            defaults.set(chineseEnabled, forKey: Self.chineseKey)
            if oldValue != chineseEnabled { configurationGeneration &+= 1 }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let updateRankingModel: (Bool, Bool) -> Void

    var enabledLanguages: Set<InputLanguage> {
        var languages = Set<InputLanguage>()
        if englishEnabled { languages.insert(.english) }
        if chineseEnabled { languages.insert(.simplifiedChinese) }
        return languages
    }

    func prepareRankingModel() {
        updateRankingModel(localModelRankingEnabled, useLargeModel)
    }

    init(defaults: UserDefaults = .standard, prepareRankingModel: @escaping (Bool, Bool) -> Void = { _, _ in }) {
        self.defaults = defaults
        updateRankingModel = prepareRankingModel
        if let data = defaults.data(forKey: Self.directInputShortcutKey),
           let shortcut = try? JSONDecoder().decode(DirectInputShortcut.self, from: data), shortcut.isValid {
            directInputShortcut = shortcut
        } else {
            directInputShortcut = .default
        }
        passthroughApplications = Set((defaults.stringArray(forKey: Self.passthroughApplicationsKey) ?? [])
            .filter { !$0.isEmpty })
        defaults.register(defaults: [
            Self.englishKey: true,
            Self.chineseKey: true,
            Self.pinyinCorrectionKey: 1,
            Self.localModelRankingKey: true,
        ])
        for key in ["typing.aiComparison", "typing.aiContext", "typing.aiWeight",
                    "development.kenLMRanking", "development.fullCoverageFirst", "typing.automaticConfirmation"] {
            defaults.removeObject(forKey: key)
        }
        englishEnabled = defaults.bool(forKey: Self.englishKey)
        chineseEnabled = defaults.bool(forKey: Self.chineseKey)
        // Both legacy enabled modes map to the single switch.
        let savedCorrection = defaults.integer(forKey: Self.pinyinCorrectionKey)
        pinyinCorrectionEnabled = savedCorrection == 1 || savedCorrection == 2
        useLargeModel = defaults.bool(forKey: Self.largeModelKey)
        localModelRankingEnabled = defaults.bool(forKey: Self.localModelRankingKey)
        punctuationCandidatesEnabled = defaults.bool(forKey: Self.punctuationCandidatesKey)
        if let saved = defaults.string(forKey: Self.punctuationKey) {
            punctuationBehavior = PunctuationBehavior(rawValue: saved) ?? .asTyped
        } else {
            punctuationBehavior = .asTyped
        }
    }
}
