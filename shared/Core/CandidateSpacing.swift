import Foundation

/// Acceptance decoration stays separate from candidate bytes and learning evidence.
public struct CandidateSpacing: Sendable {
    public let prefix: String

    public init(commit: InputCommit, before: String? = nil) {
        self.init(text: commit.text, before: commit.candidate?.isPunctuation == true ? nil : before)
    }

    public init(text: String, before: String?) {
        func isEnglish(_ scalar: Unicode.Scalar?) -> Bool {
            scalar.map { $0.isASCII && CharacterSet.letters.contains($0) } == true
        }
        let previousCharacter = before?.last
        let previous = previousCharacter?.unicodeScalars.first
        let first = text.unicodeScalars.first
        let needsSeparator = (previousCharacter.map { !$0.isWhitespace } == true && isEnglish(first))
            || (isEnglish(previous) && first?.properties.isIdeographic == true)
        prefix = needsSeparator ? " " : ""
    }
}
