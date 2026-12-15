import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

/// Acceptance decoration stays separate from candidate bytes and learning evidence.
struct CandidateSpacing {
    let prefix: String

    init(commit: InputCommit, before: String? = nil) {
        func isEnglish(_ scalar: Unicode.Scalar?) -> Bool {
            scalar.map { $0.isASCII && CharacterSet.letters.contains($0) } == true
        }
        let previousCharacter = before?.last
        let previous = previousCharacter?.unicodeScalars.first
        let first = commit.text.unicodeScalars.first
        let needsSeparator = (previousCharacter.map { !$0.isWhitespace } == true && isEnglish(first))
            || (isEnglish(previous) && first?.properties.isIdeographic == true)
        prefix = commit.candidate?.isPunctuation != true && needsSeparator ? " " : ""
    }
}
