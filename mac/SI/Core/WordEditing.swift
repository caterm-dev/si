import Foundation

/// The decoder supplies one exact Han character per source syllable. Keep source cuts
/// immutable even when a replacement joins words or splits a lexical edge.
public struct WordEditing: Sendable {
    public let candidateID: String
    public private(set) var characters: [Character]
    public private(set) var range: Range<Int>
    public private(set) var choices: [InputCandidate] = []
    public private(set) var selected = 0
    public private(set) var revision = UUID()
    private let syllables: [String]
    private var ends: [Int]
    private var accepted: [Range<Int>: InputCommit] = [:]
    private var confirmedRanges: Set<Range<Int>> = []

    public var text: String { String(characters) }
    public var spelling: String { syllables[range].joined() }
    public var reading: String { syllables[range].joined(separator: " ") }
    public var evidence: [InputCommit] { accepted.sorted { $0.key.lowerBound < $1.key.lowerBound }.map(\.value) }

    public var blocks: [Range<Int>] {
        let cuts = [0] + ends.filter { $0 < range.lowerBound }
            + (range.lowerBound == 0 ? [] : [range.lowerBound])
            + [range.upperBound] + ends.filter { $0 > range.upperBound }
        return zip(cuts, cuts.dropFirst()).map { $0..<$1 }
    }

    public func confirmed(_ block: Range<Int>) -> Bool { confirmedRanges.contains(block) }
    public var isCurrentWordConfirmed: Bool { confirmed(range) }

    init?(input: String, candidate: InputCandidate, backwards: Bool) {
        let cuts = candidate.sourceSegmentBoundaries
        let words = candidate.wordEnds
        guard Self.eligible(candidate), words.count > 1, words.last == cuts.count,
              cuts.last == input.count, cuts.count == candidate.text.count,
              zip([0] + words, words).allSatisfy({ $0 < $1 }) else { return nil }
        let source = Array(input)
        var pieces: [String] = []
        var start = 0
        for cut in cuts {
            guard cut > start, cut <= source.count else { return nil }
            pieces.append(String(source[start..<cut]))
            start = cut
        }
        candidateID = candidate.id
        characters = Array(candidate.text)
        syllables = pieces
        ends = words
        range = backwards ? words[words.count - 2]..<cuts.count : 0..<words[0]
    }

    private static func eligible(_ row: InputCandidate) -> Bool {
        row.language == .simplifiedChinese && !row.isMixed && !row.isPartial && !row.hasCompletion
            && !row.isUserPhrase && !row.hasLiteralSegments && !row.requiresExplicitSelection
            && !row.isPunctuation && !row.wordEnds.isEmpty
    }

    mutating func select(_ block: Range<Int>) {
        guard blocks.contains(block), block != range else { return }
        range = block
        invalidate()
    }

    mutating func move(backwards: Bool) {
        if backwards {
            let end = range.lowerBound == 0 ? characters.count : range.lowerBound
            range = (ends.last { $0 < end } ?? 0)..<end
        } else {
            let start = range.upperBound == characters.count ? 0 : range.upperBound
            range = start..<(ends.first { $0 > start } ?? characters.count)
        }
        invalidate()
    }

    mutating func resize(by delta: Int) {
        let end = range.upperBound + delta
        guard end > range.lowerBound, end <= characters.count else { return }
        range = range.lowerBound..<end
        invalidate()
    }

    private mutating func invalidate() {
        revision = UUID()
        choices = []
        selected = 0
    }

    mutating func load(_ rows: [InputCandidate]) {
        var cuts: [Int] = []
        for syllable in syllables[range] { cuts.append((cuts.last ?? 0) + syllable.count) }
        let current = String(characters[range])
        choices = [InputCandidate(text: current, language: .simplifiedChinese, score: 0)]
        for row in rows where Self.eligible(row) && row.sourceSegmentBoundaries == cuts
            && row.text.count == range.count && !choices.contains(where: { $0.text == row.text }) {
            choices.append(row)
            if choices.count == 27 { break }
        }
    }

    mutating func navigate(by delta: Int) {
        guard !choices.isEmpty else { return }
        selected = min(max(0, selected + delta), choices.count - 1)
    }

    mutating func choose(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        let row = choices[index]
        // Confirming the current first choice is a real editing action, even when
        // no text changes. Presentation acknowledgement is separate from learning.
        confirmedRanges = confirmedRanges.filter { !$0.overlaps(range) }
        confirmedRanges.insert(range)
        if index != 0 {
            accepted = accepted.filter { !$0.key.overlaps(range) }
            accepted[range] = InputCommit(input: spelling, candidate: row, reason: .explicitSelection)
            characters.replaceSubrange(range, with: row.text)
        }
        ends = blocks.map(\.upperBound)
        if range.upperBound < characters.count { move(backwards: false) }
        else { invalidate() }
    }
}
