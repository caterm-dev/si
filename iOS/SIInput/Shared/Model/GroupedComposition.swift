/// One source unit per ambiguous key or exact grapheme. No guessed letter is
/// substituted for the source. Brackets explicitly display unresolved groups.
struct GroupedComposition {
    struct Unit {
        let letters: String
        let ambiguous: Bool
        var source: String { ambiguous ? "[\(letters)]" : letters }
    }
    private(set) var units: [Unit] = []
    private(set) var cursor = 0
    var isEmpty: Bool { units.isEmpty }
    var source: String { units.map(\.source).joined() }
    var groups: [String] { units.map(\.letters) }
    var hasAmbiguity: Bool { units.contains { $0.ambiguous } }
    var beforeCaret: String { units.prefix(cursor).map(\.source).joined() }
    var afterCaret: String { units.dropFirst(cursor).map(\.source).joined() }

    mutating func insertGroup(_ letters: String) {
        guard (1...3).contains(letters.count), letters.allSatisfy({ $0.isASCII && $0.isLetter }) else { return }
        if letters.count == 1 { insertLiteral(letters); return }
        units.insert(Unit(letters: letters, ambiguous: true), at: cursor)
        cursor += 1
    }

    mutating func insertLiteral(_ text: String) {
        // Re-form exact neighboring runs so combining scalars delete and move
        // as whole graphemes, including insertion in the middle of the buffer.
        var start = cursor
        var end = cursor
        while start > 0 && !units[start - 1].ambiguous { start -= 1 }
        while end < units.count && !units[end].ambiguous { end += 1 }
        let before = units[start..<cursor].map(\.letters).joined()
        let after = units[cursor..<end].map(\.letters).joined()
        let replacement = (before + text + after).map { Unit(letters: String($0), ambiguous: false) }
        let insertionEnd = (before + text).utf16.count
        units.replaceSubrange(start..<end, with: replacement)
        cursor = start
        var offset = 0
        for unit in replacement {
            guard offset < insertionEnd else { break }
            offset += unit.letters.utf16.count
            cursor += 1
        }
    }

    mutating func deleteBackward() {
        guard cursor > 0 else { return }
        units.remove(at: cursor - 1)
        cursor -= 1
        insertLiteral("")
    }

    mutating func move(by offset: Int) { cursor += max(-cursor, min(offset, units.count - cursor)) }

    mutating func consume(_ count: Int) {
        guard (1...units.count).contains(count) else { return }
        units.removeFirst(count)
        cursor = max(0, cursor - count)
    }

    func sourcePrefix(_ count: Int) -> String { units.prefix(count).map(\.source).joined() }
}
