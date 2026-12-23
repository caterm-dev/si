import Foundation
import SICore

struct KeyboardProfile: Equatable, Sendable, Codable {
    enum Theme: String, Codable, CaseIterable { case system, light, dark }

    var correction = true
    var ranking = true
    var punctuationBehavior = PunctuationBehavior.smart.rawValue
    static let defaultPunctuation = PunctuationConfiguration(
        defaultStyle: .english, overrides: [.comma: .chinese, .period: .chinese])
    var punctuation = KeyboardProfile.defaultPunctuation
    var punctuationCandidates = false
    var smartSpacing = true
    // Absent in older snapshots.
    private var predictionEnabled: Bool?
    var nextWordSuggestions: Bool {
        get { predictionEnabled ?? true }
        set { predictionEnabled = newValue }
    }
    var theme = Theme.system

    // Older snapshots omit the preference. Unknown identifiers also follow iOS.
    private var displayLanguageID: String?
    var displayLanguage: KeyboardLanguage {
        get { displayLanguageID.flatMap(KeyboardLanguage.init(rawValue:)) ?? .system }
        set { displayLanguageID = newValue == .system ? nil : newValue.rawValue }
    }

    var candidateSize = 19
    var commands = QuickCommandConfiguration()
    var phrases: [UserPhrase] = []

    var behavior: PunctuationBehavior { PunctuationBehavior(rawValue: punctuationBehavior) ?? .smart }

    func validated() throws -> Self {
        guard (14...28).contains(candidateSize), PunctuationBehavior(rawValue: punctuationBehavior) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var checked = self
        checked.displayLanguage = displayLanguage
        checked.phrases = try UserDictionary(entries: phrases).entries
        return checked
    }
}

/// Only SIInput writes this snapshot. SIKeyboard can read it without Full Access.
actor KeyboardProfileStore {
    static let shared = KeyboardProfileStore()
    private var lastRevision = 0
    private let directory: URL?

    init(directory: URL? = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: "group.si.caterm.com.ios")) {
        self.directory = directory
    }

    private func file() throws -> URL {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        return directory.appendingPathComponent("keyboard-v1.json")
    }

    func read(createIfMissing: Bool = false) throws -> KeyboardProfile {
        let url = try file()
        do {
            return try JSONDecoder().decode(KeyboardProfile.self, from: Data(contentsOf: url)).validated()
        } catch CocoaError.fileReadNoSuchFile {
            let defaults = KeyboardProfile()
            // The extension only reads the group. Publish a snapshot on first app launch.
            if createIfMissing { try persist(defaults) }
            return defaults
        }
    }

    func write(_ profile: KeyboardProfile, revision: Int) throws {
        guard revision > lastRevision else { return }
        lastRevision = revision
        try persist(profile)
    }

    private func persist(_ profile: KeyboardProfile) throws {
        let data = try JSONEncoder().encode(profile.validated())
        try data.write(to: file(), options: [.atomic, .completeFileProtection])
    }
}
