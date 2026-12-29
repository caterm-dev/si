import Foundation
import SICore

/// Host writes remain on the main actor. The grouped Rust query is cancellable,
/// local and independent of the containing app's Layout Lab target text.
@MainActor
final class GroupedKeyboardSession {
    var insert: (String) -> Void = { _ in }
    var erase: () -> Void = {}
    var mark: (String, NSRange) -> Void = { _, _ in }
    var moveDocument: (Int) -> Void = { _ in }
    var valid: () -> Bool = { true }
    var preceding: () -> String? = { nil }
    var profile: () -> KeyboardProfile = { KeyboardProfile() }
    var willCompose: () -> Void = {}
    var willReturn: () -> Void = {}
    var excludeFromLearning: () -> Void = {}
    var didChange: () -> Void = {}
    private(set) var composition = GroupedComposition()
    private(set) var rows: [InputCandidate] = []
    private(set) var pending = false
    private var interpretations: [String: GroupedInputCandidate] = [:]
    private var task: Task<Void, Never>?
    private var requestID = UUID()
    private var queue: [(text: String, group: Bool, emoji: Bool)] = []
    private var spacingContext: String?
    var buffer: String { composition.source }
    var command: QuickCommand? { profile().commands.command(for: buffer) }
    var spelling: KeyboardSpelling {
        KeyboardSpelling(beforeCaret: composition.beforeCaret, afterCaret: composition.afterCaret)
    }

    func reset(notify: Bool = true) {
        task?.cancel()
        task = nil
        requestID = UUID()
        pending = false
        queue = []
        composition = GroupedComposition()
        interpretations = [:]
        rows = []
        spacingContext = nil
        if notify { didChange() }
    }

    func cancel() {
        if valid(), !buffer.isEmpty { mark("", NSRange(location: 0, length: 0)) }
        reset()
    }

    func move(by offset: Int) {
        guard valid() else { reset(); return }
        guard queue.isEmpty else { return }
        if buffer.isEmpty { moveDocument(offset); didChange(); return }
        composition.move(by: offset)
        updateMark()
        didChange()
    }

    func backspace() {
        guard valid() else { reset(); return }
        if !queue.isEmpty { queue.removeLast(); return }
        if buffer.isEmpty { erase(); didChange(); return }
        composition.deleteBackward()
        updateMark()
        refresh()
    }

    func typeGroup(_ letters: String) {
        guard valid() else { reset(); return }
        guard (1...3).contains(letters.count), letters.allSatisfy({ $0.isASCII && $0.isLetter }) else { return }
        if !queue.isEmpty { queue.append((letters, true, false)); return }
        begin()
        composition.insertGroup(letters)
        updateMark()
        refresh()
    }

    func type(_ key: String, emoji: Bool = false) {
        guard valid() else { reset(); return }
        if !queue.isEmpty { queue.append((key, false, emoji)); return }
        if key == "\n", !emoji {
            if buffer.isEmpty {
                willReturn()
                guard valid() else { reset(); return }
                insert(key)
                didChange()
            } else { commitLiteral() }
        } else if key == " ", !emoji {
            if buffer.isEmpty { insert(key); didChange() }
            else if pending { queue.append((key, false, false)) }
            else { commit(index: 0) }
        } else if buffer.isEmpty, emoji || key.first?.isLetter != true {
            insert(key)
            didChange()
        } else if emoji || key.first?.isLetter == true || key.first?.isNumber == true ||
                    CompositionBoundary.keepsInComposition(text: key, behavior: .confirmCandidate) {
            begin()
            composition.insertLiteral(key)
            updateMark()
            refresh()
        } else {
            if pending { queue.append((key, false, false)); return }
            let boundary = CompositionBoundary.resolve(text: key, selected: rows.first,
                explicitlySelected: false, behavior: .confirmCandidate)
            if let choice = boundary.candidate, let index = rows.firstIndex(where: { $0.id == choice.id }) {
                commit(index: index, suffix: boundary.replacement ?? key)
            } else {
                composition.insertLiteral(key)
                updateMark()
                refresh()
            }
        }
    }

    func select(_ index: Int) {
        guard !pending, queue.isEmpty, rows.indices.contains(index), valid() else { return }
        commit(index: index)
    }

    func runCommand() {
        guard valid(), queue.isEmpty, let command else { return }
        reset(notify: false)
        excludeFromLearning()
        insert(profile().commands.generate(command))
        didChange()
    }

    private func begin() {
        guard buffer.isEmpty else { return }
        willCompose()
        spacingContext = preceding()
    }

    private func updateMark() {
        mark(buffer, NSRange(location: composition.beforeCaret.utf16.count, length: 0))
    }

    private func commitLiteral(suffix: String = "") {
        let text = buffer
        excludeFromLearning()
        reset(notify: false)
        insert(text + suffix)
        didChange()
    }

    private func commit(index: Int, suffix: String = "") {
        guard valid(), rows.indices.contains(index) else { return }
        guard let row = interpretations[rows[index].id] else { commitLiteral(suffix: suffix); return }
        guard (1...composition.units.count).contains(row.consumedKeyCount) else { return }
        let before = spacingContext
        let remaining = composition.units.count - row.consumedKeyCount
        let prefix = profile().smartSpacing ? CandidateSpacing(text: row.text, before: before).prefix : ""
        composition.consume(row.consumedKeyCount)
        insert(prefix + row.text + suffix)
        if remaining > 0, valid() {
            spacingContext = preceding()
            updateMark()
        }
        refresh()
    }

    private func refresh() {
        task?.cancel()
        requestID = UUID()
        if buffer.isEmpty {
            reset(notify: false)
            didChange()
            return
        }
        let source = composition.groups
        let id = requestID
        pending = true
        didChange()
        task = Task { [weak self] in
            let generated = await CandidateEngine.groupedCandidates(for: source, includesPrefixes: true)
            guard let self, !Task.isCancelled, id == self.requestID else { return }
            guard self.valid() else { self.reset(); return }
            var interpretations: [String: GroupedInputCandidate] = [:]
            var converted: [InputCandidate] = []
            for row in generated {
                let consumed = row.consumedKeyCount < source.count
                    ? self.composition.sourcePrefix(row.consumedKeyCount).count : nil
                let candidate = InputCandidate(text: row.text,
                    language: row.language == .english ? .english : .simplifiedChinese,
                    score: Int(row.score.rounded(.towardZero)), isMixed: row.language == .mixed,
                    consumedInputCount: consumed, rankingScore: row.score, lexicalTokenCount: row.lexicalTokenCount)
                if interpretations[candidate.id] == nil {
                    interpretations[candidate.id] = row
                    converted.append(candidate)
                }
            }
            converted.append(InputCandidate(text: self.buffer, language: nil, score: 0))
            self.rows = CandidateShortlist.candidates(from: converted)
            self.interpretations = interpretations
            self.pending = false
            self.task = nil
            self.didChange()
            let keys = self.queue
            self.queue = []
            for key in keys {
                if key.group { self.typeGroup(key.text) }
                else { self.type(key.text, emoji: key.emoji) }
            }
        }
    }
}
