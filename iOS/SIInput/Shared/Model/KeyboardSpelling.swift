import SICore

/// Display-only segmentation. Editing and commits always use the original buffer.
struct KeyboardSpelling: Equatable {
    var beforeCaret = ""
    var afterCaret = ""
    private var sourceCount = 0
    private var cuts = Set<Int>()

    init() {}

    init(beforeCaret: String, afterCaret: String) {
        self.beforeCaret = beforeCaret
        self.afterCaret = afterCaret
        sourceCount = beforeCaret.count + afterCaret.count
    }

    init(input: InputSession, rows: [InputCandidate], pendingFrom previousSpelling: Self? = nil) {
        let count = input.buffer.count
        sourceCount = count
        if let previousSpelling {
            // Each edit inserts at the caret or deletes immediately before it.
            // Shift only the cuts after the edit, in source character offsets.
            let delta = count - previousSpelling.sourceCount
            let start = input.cursor - max(0, delta)
            for cut in previousSpelling.cuts {
                let shifted = cut <= start ? cut : cut + delta
                if shifted > 0 && shifted < count { cuts.insert(shifted) }
            }
        } else if let whole = rows.first(where: {
            !$0.isLiteral && !$0.isPartial && !$0.hasLiteralSegments
        }) {
            cuts = Set(whole.sourceSegmentBoundaries.filter { $0 > 0 && $0 < count })
        }
        var previous: Character?
        for (index, character) in input.buffer.enumerated() {
            if cuts.contains(index), let previous, previous != "'", character != "'",
               !previous.isWhitespace, !character.isWhitespace {
                if index <= input.cursor { beforeCaret.append(" ") }
                else { afterCaret.append(" ") }
            }
            if index < input.cursor { beforeCaret.append(character) }
            else { afterCaret.append(character) }
            previous = character
        }
    }
}
