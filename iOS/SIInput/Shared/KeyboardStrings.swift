import Foundation
import SICore

/// UIKit uses the same localized resources as SwiftUI, scoped to this keyboard.
struct KeyboardStrings {
    private let bundle: Bundle

    init(_ language: KeyboardLanguage) {
        bundle = Bundle.main.url(forResource: language.identifier, withExtension: "lproj")
            .flatMap(Bundle.init(url:)) ?? .main
    }

    func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), arguments: arguments)
    }

    func description(for row: InputCandidate) -> String {
        let language: String
        if let punctuation = row.punctuationLanguage {
            language = text(punctuation == .english ? "English Punctuation" : "Chinese Punctuation")
        } else if row.isMixed {
            language = text(row.hasLiteralSegments ? "Chinese + As Typed" : "Chinese + English")
        } else {
            language = text(row.language?.displayName ?? "As Typed")
        }
        let source: String
        if row.isApplicationVocabulary { source = format("Personal Learning · %@", language) }
        else if row.isPinyinCorrection { source = format("Spelling correction · %@", language) }
        else if row.isUserPhrase { source = format("Personal · %@", language) }
        else { source = language }
        return row.consumedInputCount.map { format("First %ld characters · %@", $0, source) } ?? source
    }
}
