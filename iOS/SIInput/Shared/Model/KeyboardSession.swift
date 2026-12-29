import Foundation
import SICore

/// Keep partial steps between touch updates, including when reversing direction.
struct SpaceDrag {
    private var anchor: CGPoint

    init(start: CGPoint) { anchor = start }

    mutating func steps(to point: CGPoint) -> (characters: Int, lines: Int) {
        let characters = Int((point.x - anchor.x) / 10)
        let lines = Int((point.y - anchor.y) / 28)
        anchor.x += CGFloat(characters) * 10
        anchor.y += CGFloat(lines) * 28
        return (characters, lines)
    }
}

/// The document proxy exposes text, but does not expose visual line geometry.
enum CaretLines {
    static func offset(before: String, after: String, lines: Int) -> Int {
        let text = Array(before + after)
        let origin = before.count
        var cursor = origin
        let column = before.reversed().prefix(while: { !$0.isNewline }).count
        for _ in 0..<min(abs(lines), text.count + 1) {
            var start = cursor
            while start > 0 && !text[start - 1].isNewline { start -= 1 }
            if lines < 0 {
                guard start > 0 else { break }
                let end = start - 1
                start = end
                while start > 0 && !text[start - 1].isNewline { start -= 1 }
                cursor = start + min(column, end - start)
            } else {
                var end = cursor
                while end < text.count && !text[end].isNewline { end += 1 }
                guard end < text.count else { break }
                start = end + 1
                end = start
                while end < text.count && !text[end].isNewline { end += 1 }
                cursor = start + min(column, end - start)
            }
        }
        return cursor - origin
    }
}

/// One instance per keyboard. No proxy or UIKit object leaves the main actor.
@MainActor
final class KeyboardSession {
    var insert: (String) -> Void = { _ in }
    var setMarkedText: (String, NSRange) -> Void = { _, _ in }
    var moveDocumentCaret: (Int) -> Void = { _ in }
    var followingText: () -> String? = { nil }
    var erase: () -> Void = {}
    var precedingText: () -> String? = { nil }
    var didChange: () -> Void = {}
    var didConfirm: (InputCommit) -> Void = { _ in }
    var willReturn: () -> Void = {}
    var excludeFromSentenceLearning: () -> Void = {}
    var sentenceModel: () -> SentenceLearningModel? = { nil }
    var validDocument: () -> Bool = { true }
    var allowsSuggestions: () -> Bool = { true }

    private(set) var profile = KeyboardProfile()
    private(set) var input: InputSession
    private var ordinarySpelling = KeyboardSpelling()
    var spelling: KeyboardSpelling { layout == .grouped ? grouped.spelling : ordinarySpelling }
    private var ordinaryRows: [InputCandidate] = []
    var rows: [InputCandidate] { layout == .grouped ? grouped.rows : ordinaryRows }
    private(set) var revision = 0
    static let quickReplies = [
        "好的", "收到", "谢谢", "没问题", "OK", "👍",
        "可以", "知道了", "明白", "是的", "没事", "你好", "辛苦了", "不客气", "不好意思",
        "稍等", "马上", "在路上", "晚点回复", "Yes", "No", "Thanks", "Got it", "Sure",
        "😂", "🙏", "❤️", "😊", "👌"
    ]
    private(set) var suggestions: [String] = []
    var idleItems: [String] { suggestions.isEmpty ? Self.quickReplies : suggestions }
    private var suggestionContext: String?
    private var suggestionTask: Task<Void, Never>?
    var awaitingSuggestions: Bool { suggestionTask != nil }
    private var requestID: UUID?
    private var pendingKeys: [(text: String, isEmoji: Bool)] = []
    private var spacingContext: String?
    private var memory = ApplicationMemorySnapshot.empty
    private var activeModel: SentenceLearningModel?
    private var dictionary = UserDictionary()
    private var compositionLayout: KeyboardLayout?
    var layout: KeyboardLayout { compositionLayout ?? profile.keyboardLayout }
    var buffer: String { layout == .grouped ? grouped.buffer : input.buffer }
    private lazy var grouped: GroupedKeyboardSession = {
        let model = GroupedKeyboardSession()
        model.insert = { [weak self] in self?.insert($0) }
        model.erase = { [weak self] in self?.erase() }
        model.mark = { [weak self] in self?.setMarkedText($0, $1) }
        model.moveDocument = { [weak self] in self?.moveDocumentCaret($0) }
        model.valid = { [weak self] in self?.validDocument() == true }
        model.preceding = { [weak self] in self?.precedingText() }
        model.profile = { [weak self] in self?.profile ?? KeyboardProfile() }
        model.willCompose = { [weak self] in self?.compositionLayout = .grouped }
        model.willReturn = { [weak self] in self?.willReturn() }
        model.excludeFromLearning = { [weak self] in self?.excludeFromSentenceLearning() }
        model.didChange = { [weak self] in self?.groupedChanged() }
        return model
    }()

    private func groupedChanged() {
        if grouped.buffer.isEmpty {
            compositionLayout = nil
            ordinaryRows = []
            ordinarySpelling = KeyboardSpelling()
            ordinaryCommand = nil
        }
        clearSuggestions()
        revision &+= 1
        if buffer.isEmpty, let context = currentContext() { requestSuggestions(for: context) }
        didChange()
    }

    func typeGroup(_ letters: String) {
        guard layout == .grouped else { type(letters); return }
        grouped.typeGroup(letters)
    }

    private var ordinaryCommand: QuickCommand?
    var command: QuickCommand? { layout == .grouped ? grouped.command : ordinaryCommand }
    var awaitingCandidates: Bool { layout == .grouped ? grouped.pending : input.pendingCandidateRequest != nil }
    var showingPreviousRows: Bool { awaitingCandidates && !rows.isEmpty }

    init(engine: CandidateEngine = CandidateEngine()) {
        input = InputSession(engine: engine, candidateGeneration: .deferred)
        configure()
    }

    func apply(_ profile: KeyboardProfile, memory: ApplicationMemorySnapshot = .empty) {
        // Presentation and feedback changes leave active requests and spelling intact.
        self.profile.displayLanguage = profile.displayLanguage
        self.profile.keyHaptics = profile.keyHaptics
        guard profile != self.profile || memory != self.memory else { return }
        self.profile = profile
        self.memory = memory
        dictionary = (try? UserDictionary(entries: profile.phrases)) ?? UserDictionary()
        configure()
        ordinaryRows = []
        if layout == .grouped { groupedChanged() }
        else { refresh() }
    }

    private func configure() {
        let snapshot = activeModel.map {
            ApplicationMemorySnapshot(vocabulary: memory.vocabulary, learning: memory.learning, sentenceModel: $0)
        } ?? memory
        input.configure(languages: [.english, .simplifiedChinese], learning: memory.learning,
                        dictionary: dictionary, applicationMemory: snapshot,
                        punctuationCandidatesEnabled: false,
                        pinyinCorrectionMode: profile.correction ? .conservative : .off,
                        rerankingEnabled: profile.ranking)
    }

    func trimCaches() {
        input.trimCaches()
    }

    func reset() {
        pendingKeys.removeAll()
        input.reset()
        grouped.reset(notify: false)
        compositionLayout = nil
        refresh(predict: false)
    }

    // A host reset can already refer to another selection or document.
    // Only an explicit cancellation should remove text from the field.
    func cancelComposition() {
        if layout == .grouped { grouped.cancel(); refreshSuggestions(); return }
        if !input.buffer.isEmpty, validDocument() {
            setMarkedText("", NSRange(location: 0, length: 0))
        }
        reset()
        refreshSuggestions()
    }

    private func startSpelling() {
        compositionLayout = .standard
        let context = precedingText()
        // After marking, the proxy can include the spelling before the caret.
        spacingContext = context?.last.map(String.init)
        input.setPrecedingText(context)
    }

    private func updateMarkedText() {
        setMarkedText(input.buffer, NSRange(location: input.cursorUTF16Offset, length: 0))
    }

    private func append(_ key: String) {
        input.append(key)
        updateMarkedText()
    }

    func move(by offset: Int) {
        if layout == .grouped { grouped.move(by: offset); return }
        guard pendingKeys.isEmpty, offset != 0 else { return }
        guard validDocument() else { reset(); return }
        if input.buffer.isEmpty {
            moveDocumentCaret(offset)
            refreshSuggestions()
            return
        }
        let previous = input.cursor
        input.moveCursor(by: offset)
        guard input.cursor != previous else { return }
        updateMarkedText()
        updateDisplay()
    }

    func moveVertically(by lines: Int) {
        guard lines != 0, pendingKeys.isEmpty else { return }
        guard validDocument() else { reset(); return }
        // An active spelling stays confined to its own source characters.
        guard buffer.isEmpty, let before = precedingText(), let after = followingText() else { return }
        move(by: CaretLines.offset(before: before, after: after, lines: lines))
    }

    func backspace() {
        if layout == .grouped { grouped.backspace(); return }
        guard validDocument() else { reset(); return }
        if !pendingKeys.isEmpty { pendingKeys.removeLast(); return }
        if input.buffer.isEmpty { erase(); refreshSuggestions() }
        else {
            input.deleteBackward()
            updateMarkedText()
            refresh()
        }
    }

    func type(_ key: String, isEmoji: Bool = false) {
        if layout == .grouped { grouped.type(key, emoji: isEmoji); return }
        guard validDocument() else { reset(); return }
        if !pendingKeys.isEmpty { pendingKeys.append((key, isEmoji)); return }
        if isEmoji {
            // Some emoji (such as ℹ️) also satisfy Character.isLetter.
            if input.buffer.isEmpty { insert(key) }
            else { append(key) }
        } else if key == "\n" {
            if input.buffer.isEmpty {
                willReturn()
                guard validDocument() else { reset(); return }
                insert(key)
            } else {
                insert(input.commit())
            }
        } else if key == " " {
            if input.buffer.isEmpty { insert(key) }
            else if input.pendingCandidateRequest != nil { pendingKeys.append((key, false)); return }
            else { confirm(rows.first, first: true) }
        } else if input.buffer.isEmpty {
            if key.first?.isLetter == true {
                // Pin one immutable model through edits and prefix confirmations.
                if let model = sentenceModel() {
                    activeModel = model
                    configure()
                }
                startSpelling()
                append(key)
            } else {
                insert(key)
            }
        } else if key.first?.isLetter == true || key.first?.isNumber == true ||
                    CompositionBoundary.keepsInComposition(text: key, behavior: .confirmCandidate) {
            append(key)
        } else {
            if input.pendingCandidateRequest != nil { pendingKeys.append((key, false)); return }
            let boundary = CompositionBoundary.resolve(text: key, selected: rows.first, explicitlySelected: false,
                behavior: .confirmCandidate)
            if let choice = boundary.candidate {
                protectPrivateOutput(choice)
                insert(input.commitResult(choice, reason: .passthrough).text + (boundary.replacement ?? key))
            } else { append(key) }
        }
        refresh()
    }

    func select(_ index: Int, revision: Int) {
        if layout == .grouped {
            guard revision == self.revision else { return }
            grouped.select(index)
            return
        }
        guard revision == self.revision, input.pendingCandidateRequest == nil,
              pendingKeys.isEmpty, rows.indices.contains(index) else { return }
        guard validDocument() else { reset(); return }
        confirm(rows[index], first: index == 0)
        refresh()
    }

    func runCommand(revision: Int) {
        if layout == .grouped {
            guard revision == self.revision else { return }
            grouped.runCommand()
            return
        }
        guard revision == self.revision, pendingKeys.isEmpty, let command else { return }
        guard validDocument() else { reset(); return }
        input.reset()
        excludeFromSentenceLearning()
        insert(profile.commands.generate(command))
        refresh(predict: false)
    }

    private func clearSuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        suggestionContext = nil
        suggestions = []
    }

    private func currentContext() -> String? {
        guard profile.nextWordSuggestions, validDocument(), allowsSuggestions(),
              let text = precedingText(), !text.isEmpty else { return nil }
        return String(text.suffix(256))
    }

    /// Host edits, selection changes and keyboard activation can all change the preceding word.
    func refreshSuggestions() {
        guard buffer.isEmpty, pendingKeys.isEmpty else { return }
        let context = currentContext()
        if let context, let suggestionContext,
           context.utf8.elementsEqual(suggestionContext.utf8) { return }
        guard context != nil || suggestionContext != nil else { return }
        clearSuggestions()
        revision &+= 1
        if let context { requestSuggestions(for: context) }
        didChange()
    }

    private func requestSuggestions(for context: String) {
        suggestionContext = context
        let requestedRevision = revision
        suggestionTask = Task { [weak self] in
            let words = await CandidateEngine.nextWords(after: context)
            guard let self, !Task.isCancelled, self.revision == requestedRevision,
                  self.buffer.isEmpty else { return }
            guard self.currentContext()?.utf8.elementsEqual(context.utf8) == true else {
                self.refreshSuggestions()
                return
            }
            self.suggestionTask = nil
            if words.isEmpty { self.suggestionContext = nil }
            self.suggestions = words
            self.revision &+= 1
            self.didChange()
        }
    }

    func selectIdleItem(_ index: Int, revision: Int) {
        guard revision == self.revision, buffer.isEmpty, pendingKeys.isEmpty, !awaitingSuggestions,
              idleItems.indices.contains(index) else { return }
        guard validDocument() else { reset(); return }
        if !suggestions.isEmpty {
            guard let suggestionContext,
                  currentContext()?.utf8.elementsEqual(suggestionContext.utf8) == true else {
                refreshSuggestions()
                return
            }
        }
        let text = idleItems[index]
        let prefix = profile.smartSpacing ? CandidateSpacing(text: text, before: precedingText()).prefix : ""
        insert(prefix + text)
        refresh()
    }

    private func protectPrivateOutput(_ candidate: InputCandidate?) {
        if candidate?.isUserPhrase == true || candidate?.hasLiteralSegments == true {
            excludeFromSentenceLearning()
        }
    }

    private func confirm(_ candidate: InputCandidate?, first: Bool) {
        let reason: CommitReason = first && candidate?.requiresExplicitSelection != true
            ? .defaultAcceptance : .explicitSelection
        let commit = input.commitResult(candidate, reason: reason)
        protectPrivateOutput(commit.candidate)
        ordinaryRows = [] // A prefix remainder starts a new candidate list.
        let prefix = profile.smartSpacing && candidate?.isLiteral == false
            ? CandidateSpacing(commit: commit, before: spacingContext).prefix : ""
        insert(prefix + commit.text)
        if !commit.remainingInput.isEmpty, validDocument() {
            startSpelling()
            updateMarkedText()
        }
        if commit.canLearn { didConfirm(commit) }
    }

    private func candidateRows() -> [InputCandidate] {
        let shortlist = CandidateShortlist.candidates(from: input.candidates)
        // A same-language prefix with the same title would leave an unexpected remainder.
        let whole = Dictionary(grouping: shortlist.lazy.filter { !$0.isPartial }, by: \.text)
        return shortlist.filter { row in
            guard row.isPartial, let matches = whole[row.text] else { return true }
            return !matches.contains {
                $0.language == row.language && $0.isMixed == row.isMixed &&
                    $0.punctuationLanguage == row.punctuationLanguage
            }
        }
    }

    private func updateDisplay() {
        ordinarySpelling = KeyboardSpelling(input: input, rows: rows, pendingFrom: showingPreviousRows ? ordinarySpelling : nil)
        didChange()
    }

    private func refresh(predict: Bool = true) {
        if input.buffer.isEmpty { compositionLayout = nil }
        if input.buffer.isEmpty { spacingContext = nil }
        if input.buffer.isEmpty, activeModel != nil {
            activeModel = nil
            configure()
        }
        clearSuggestions()
        // Keep the last completed buttons in place during edits. The core's
        // temporary literal is for exact submission, not a candidate update.
        let nextCommand = profile.commands.command(for: input.buffer)
        if input.pendingCandidateRequest == nil {
            ordinaryRows = candidateRows()
        } else if command != nil || nextCommand != nil {
            ordinaryRows = []
        }
        ordinaryCommand = nextCommand
        if !showingPreviousRows { revision &+= 1 }
        if predict, input.buffer.isEmpty, pendingKeys.isEmpty, let context = currentContext() {
            requestSuggestions(for: context)
        }
        updateDisplay()
        if let request = input.pendingCandidateRequest {
            guard request.id != requestID else { return }
            requestID = request.id
            Task { [weak self] in
                let result = await Task.detached(priority: .userInitiated) { request.generate() }.value
                guard let self, request.id == self.requestID else { return }
                guard self.validDocument() else { self.reset(); return }
                if self.input.accept(result) { self.refresh() }
            }
        } else {
            requestID = nil
            // Resolve a fast Space or punctuation press against the right revision, then replay in order.
            let keys = pendingKeys
            pendingKeys.removeAll()
            for key in keys { type(key.text, isEmoji: key.isEmoji) }
        }
    }
}
