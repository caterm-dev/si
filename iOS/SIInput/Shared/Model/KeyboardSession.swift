import Foundation
import SICore

/// One instance per keyboard. No proxy or UIKit object leaves the main actor.
@MainActor
final class KeyboardSession {
    var insert: (String) -> Void = { _ in }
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
    private(set) var spelling = KeyboardSpelling()
    private(set) var rows: [InputCandidate] = []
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
    private var punctuation = ChinesePunctuation()
    private var requestID: UUID?
    private var pendingKeys: [String] = []
    private var memory = ApplicationMemorySnapshot.empty
    private var activeModel: SentenceLearningModel?
    private var dictionary = UserDictionary()

    private(set) var command: QuickCommand?
    var showingPreviousRows: Bool { input.pendingCandidateRequest != nil && !rows.isEmpty }

    init(engine: CandidateEngine = CandidateEngine()) {
        input = InputSession(engine: engine, candidateGeneration: .deferred)
        configure()
    }

    func apply(_ profile: KeyboardProfile, memory: ApplicationMemorySnapshot = .empty) {
        // A display change must leave active requests, spelling and punctuation state intact.
        self.profile.displayLanguage = profile.displayLanguage
        guard profile != self.profile || memory != self.memory else { return }
        self.profile = profile
        self.memory = memory
        dictionary = (try? UserDictionary(entries: profile.phrases)) ?? UserDictionary()
        punctuation = ChinesePunctuation()
        configure()
        rows = []
        refresh()
    }

    private func configure() {
        let snapshot = activeModel.map {
            ApplicationMemorySnapshot(vocabulary: memory.vocabulary, learning: memory.learning, sentenceModel: $0)
        } ?? memory
        input.configure(languages: [.english, .simplifiedChinese], learning: memory.learning,
                        dictionary: dictionary, applicationMemory: snapshot,
                        punctuationCandidatesEnabled: profile.punctuationCandidates,
                        pinyinCorrectionMode: profile.correction ? .conservative : .off,
                        rerankingEnabled: profile.ranking)
    }

    func trimCaches() {
        input.trimCaches()
    }

    func reset() {
        pendingKeys.removeAll()
        punctuation = ChinesePunctuation()
        input.reset()
        refresh(predict: false)
    }

    func move(by offset: Int) {
        guard pendingKeys.isEmpty else { return }
        input.moveCursor(by: offset)
        updateDisplay()
    }

    func backspace() {
        guard validDocument() else { reset(); return }
        if !pendingKeys.isEmpty { pendingKeys.removeLast(); return }
        if input.buffer.isEmpty { erase(); refreshSuggestions() }
        else { input.deleteBackward(); refresh() }
    }

    func type(_ key: String) {
        guard validDocument() else { reset(); return }
        if !pendingKeys.isEmpty { pendingKeys.append(key); return }
        if key == "\n" {
            if input.buffer.isEmpty {
                willReturn()
                guard validDocument() else { reset(); return }
                insert(key)
            } else {
                insert(input.commit())
            }
        } else if key == " " {
            if input.buffer.isEmpty { insert(key) }
            else if input.pendingCandidateRequest != nil { pendingKeys.append(key); return }
            else { confirm(rows.first, first: true) }
        } else if input.buffer.isEmpty {
            if key.first?.isLetter == true || (profile.punctuationCandidates && PunctuationCandidates.recognizes(key)) {
                // Pin one immutable model through edits and prefix confirmations.
                if let model = sentenceModel() {
                    activeModel = model
                    configure()
                }
                input.setPrecedingText(precedingText())
                input.append(key)
            } else {
                insert(punctuation.replacement(for: key, configuration: profile.punctuation) ?? key)
            }
        } else if key.first?.isLetter == true || key.first?.isNumber == true ||
                    CompositionBoundary.keepsInComposition(text: key, behavior: profile.behavior) {
            input.append(key)
        } else {
            if input.pendingCandidateRequest != nil { pendingKeys.append(key); return }
            let boundary = CompositionBoundary.resolve(text: key, selected: rows.first, explicitlySelected: false,
                behavior: profile.behavior, punctuation: &punctuation, configuration: profile.punctuation)
            if let choice = boundary.candidate {
                protectPrivateOutput(choice)
                insert(input.commitResult(choice, reason: .passthrough).text + (boundary.replacement ?? key))
            } else { input.append(key) }
        }
        refresh()
    }

    func select(_ index: Int, revision: Int) {
        guard revision == self.revision, input.pendingCandidateRequest == nil,
              pendingKeys.isEmpty, rows.indices.contains(index) else { return }
        guard validDocument() else { reset(); return }
        confirm(rows[index], first: index == 0)
        refresh()
    }

    func runCommand(revision: Int) {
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
        guard input.buffer.isEmpty, pendingKeys.isEmpty else { return }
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
                  self.input.buffer.isEmpty else { return }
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
        guard revision == self.revision, input.buffer.isEmpty, pendingKeys.isEmpty, !awaitingSuggestions,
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
        rows = [] // A prefix remainder starts a new candidate list.
        let prefix = profile.smartSpacing && candidate?.isLiteral == false
            ? CandidateSpacing(commit: commit, before: precedingText()).prefix : ""
        insert(prefix + commit.text)
        if !commit.remainingInput.isEmpty { input.setPrecedingText(precedingText()) }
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
        spelling = KeyboardSpelling(input: input, rows: rows, pendingFrom: showingPreviousRows ? spelling : nil)
        didChange()
    }

    private func refresh(predict: Bool = true) {
        if input.buffer.isEmpty, activeModel != nil {
            activeModel = nil
            configure()
        }
        clearSuggestions()
        // Keep the last completed buttons in place during edits. The core's
        // temporary literal is for exact submission, not a candidate update.
        let nextCommand = profile.commands.command(for: input.buffer)
        if input.pendingCandidateRequest == nil {
            rows = candidateRows()
        } else if command != nil || nextCommand != nil {
            rows = []
        }
        command = nextCommand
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
            for key in keys { type(key) }
        }
    }
}
