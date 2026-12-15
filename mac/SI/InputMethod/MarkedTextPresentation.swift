import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

/// Spaces decorate marked spelling only; editing and commits always use the session buffer.
struct MarkedTextPresentation {
    let text: String
    let cursorUTF16Offset: Int
    private let source: [Character]
    private let boundaries: Set<Int>

    init(buffer: String, cursor: Int, candidates: [InputCandidate], previous: Self? = nil) {
        let source = Array(buffer)
        // Prefix choices describe only consumed spelling. Use a complete hypothesis so
        // their unconverted remainder never acquires guessed syllable/word boundaries.
        let candidate = candidates.first { !$0.isLiteral && !$0.isPartial && !$0.hasLiteralSegments && !$0.requiresExplicitSelection }
        let boundaries = candidate.map { Set($0.sourceSegmentBoundaries) }
            ?? previous?.retainedBoundaries(for: source) ?? []
        self.source = source
        self.boundaries = Set(boundaries.filter { $0 > 0 && $0 < source.count })
        var display = ""
        var caret = 0
        for (offset, character) in source.enumerated() {
            if offset > 0, boundaries.contains(offset), source[offset - 1] != "'", character != "'",
               !source[offset - 1].isWhitespace, !character.isWhitespace {
                display.append(" ")
            }
            if offset == cursor { caret = display.utf16.count }
            display.append(character)
        }
        text = display
        cursorUTF16Offset = cursor >= source.count ? display.utf16.count : caret
    }

    /// Keep display cuts in unchanged source runs while conversion is pending.
    /// Scalar comparison avoids treating canonically equivalent edits as byte-identical.
    private func retainedBoundaries(for next: [Character]) -> Set<Int> {
        var prefix = 0
        while prefix < min(source.count, next.count),
              source[prefix].unicodeScalars.elementsEqual(next[prefix].unicodeScalars) {
            prefix += 1
        }
        var suffix = 0
        while suffix < min(source.count, next.count) - prefix,
              source[source.count - suffix - 1].unicodeScalars.elementsEqual(next[next.count - suffix - 1].unicodeScalars) {
            suffix += 1
        }
        return Set(boundaries.compactMap { boundary in
            if boundary <= prefix { return boundary }
            if boundary >= source.count - suffix { return boundary + next.count - source.count }
            return nil
        })
    }
}
