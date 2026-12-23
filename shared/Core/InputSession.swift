import Foundation

/// Immutable, transient work for one composition revision. No client/UI objects cross this boundary.
public struct CandidateRequest: Sendable {
    public let id = UUID()
    fileprivate let work: CandidateWork
    fileprivate let input: String
    fileprivate let languages: Set<InputLanguage>
    fileprivate let engine: CandidateEngine
    fileprivate let learning: LearningProfile
    fileprivate let dictionary: UserDictionary
    fileprivate let now: Date
    fileprivate let context: CandidateContext?
    fileprivate let precedingText: String?
    fileprivate let precedingTextCache: PrecedingTextCache?
    fileprivate let applicationMemory: ApplicationMemorySnapshot

    public func generate() -> CandidateResult {
        let candidates = engine.candidates(for: input, languages: languages, learning: learning, dictionary: dictionary,
                                           now: now, context: context,
                                           applicationMemory: applicationMemory, precedingText: precedingText,
                                           precedingTextCache: precedingTextCache, work: work)
        return CandidateResult(requestID: id, candidates: candidates, isCancelled: work.isCancelled)
    }

    public func generatePreview() -> CandidateResult {
        let candidates = engine.previewCandidates(
            for: input, languages: languages, learning: learning, dictionary: dictionary, now: now, context: context,
            applicationMemory: applicationMemory, precedingText: precedingText, precedingTextCache: precedingTextCache, work: work)
        return CandidateResult(requestID: id, candidates: candidates, isPreview: true, isCancelled: work.isCancelled)
    }

    public func cancel() { work.cancel() }
    public var isCancelled: Bool { work.isCancelled }
}

public struct CandidateResult: Sendable {
    fileprivate let requestID: UUID
    public let candidates: [InputCandidate]
    public let isPreview: Bool
    public let isCancelled: Bool

    fileprivate init(requestID: UUID, candidates: [InputCandidate], isPreview: Bool = false, isCancelled: Bool = false) {
        self.requestID = requestID
        self.candidates = candidates
        self.isPreview = isPreview
        self.isCancelled = isCancelled
    }
}

public struct InputSession: Sendable {
    public enum CandidateGeneration: Sendable { case synchronous, deferred }
    public static let contextLifetime: TimeInterval = 5 * 60
    private struct RecentContext: Sendable {
        let candidate: CandidateContext
        let committedAt: Date
    }
    private struct PendingWordTab: Sendable {
        let requestID: UUID
        let candidateID: String?
        let backwards: Bool
        var steps = 0
    }
    private var pendingWordTab: PendingWordTab?
    private(set) var wordEditing: WordEditing?
    private(set) var wordRequest: CandidateRequest?

    /// Called only after the controller's settings, modifier and secure/direct-input guards.
    /// Every Tab during a nonempty composition is consumed, even without an editable path.
    mutating func handleWordTab(candidate: InputCandidate?, backwards: Bool) -> Bool {
        guard !buffer.isEmpty else { return false }
        if wordEditing != nil {
            changeWord { $0.move(backwards: backwards) }
        } else if let request = pendingCandidateRequest {
            if pendingWordTab?.requestID == request.id {
                pendingWordTab?.steps += backwards ? -1 : 1
            } else {
                pendingWordTab = PendingWordTab(requestID: request.id,
                    candidateID: hasCandidatePreview && candidate?.isLiteral == false ? candidate?.id : nil, backwards: backwards)
            }
        } else if let candidate {
            _ = beginWordEditing(candidate, backwards: backwards)
        }
        return true
    }

    /// Other composition actions cancel an unfulfilled Tab, so a late result cannot
    /// enter editing after navigation, confirmation or Escape.
    mutating func cancelPendingWordTab() { pendingWordTab = nil }

    mutating func beginWordEditing(_ row: InputCandidate, backwards: Bool) -> Bool {
        guard pendingCandidateRequest == nil, candidates.contains(row),
              let edit = WordEditing(input: buffer, candidate: row, backwards: backwards) else { return false }
        wordEditing = edit
        requestWords()
        return true
    }

    mutating func changeWord(_ change: (inout WordEditing) -> Void) {
        guard var edit = wordEditing else { return }
        let old = edit.revision
        change(&edit)
        wordEditing = edit
        if edit.revision != old { requestWords() }
    }

    private mutating func requestWords() {
        wordRequest?.cancel()
        guard let edit = wordEditing else { return }
        var local = engine
        local.pinyinCorrectionMode = .off
        local.rerankingEnabled = false
        wordRequest = CandidateRequest(work: CandidateWork(cache: CandidateGenerationCache()),
            input: edit.spelling, languages: languages, engine: local, learning: learning, dictionary: dictionary,
            now: .now, context: nil, precedingText: nil, precedingTextCache: nil, applicationMemory: applicationMemory)
    }

    @discardableResult
    mutating func acceptWords(_ result: CandidateResult) -> Bool {
        guard wordRequest?.id == result.requestID, wordRequest?.isCancelled == false,
              !result.isPreview, !result.isCancelled else { return false }
        wordRequest = nil
        wordEditing?.load(result.candidates)
        return true
    }

    mutating func endWordEditing() {
        cancelPendingWordTab()
        wordRequest?.cancel()
        wordRequest = nil
        wordEditing = nil
    }

    mutating func commitWords() -> (InputCommit, [InputCommit])? {
        guard let edit = wordEditing else { return nil }
        let row = InputCandidate(text: edit.text, language: .simplifiedChinese, score: 0)
        let commit = InputCommit(input: buffer, candidate: row, reason: .passthrough)
        reset()
        return (commit, edit.evidence)
    }

    public private(set) var buffer = ""
    public private(set) var cursor = 0
    public var cursorUTF16Offset: Int { buffer.prefix(cursor).utf16.count }
    public private(set) var candidates: [InputCandidate] = []
    public private(set) var pendingCandidateRequest: CandidateRequest?
    public private(set) var hasCandidatePreview = false
    private var languages: Set<InputLanguage> = Set(InputLanguage.allCases)
    private var engine: CandidateEngine
    private let candidateGeneration: CandidateGeneration
    private var learning = LearningProfile()
    private var dictionary = UserDictionary()
    private var applicationMemory: ApplicationMemorySnapshot = .empty
    private var usesContext = false
    private var recentContext: RecentContext?
    private var precedingText: String?
    private var precedingTextCache: PrecedingTextCache?
    private var generationCache: CandidateGenerationCache?
    private var contextGeneration: UInt64 = 0
    private var configurationGeneration: UInt64 = 0
    private var compositionLearning = CompositionLearning()
    private var compositionLearningEnabled = false

    public init(engine: CandidateEngine = CandidateEngine(), candidateGeneration: CandidateGeneration = .synchronous) {
        self.engine = engine
        self.candidateGeneration = candidateGeneration
    }

    public mutating func configure(languages: Set<InputLanguage>, learning: LearningProfile = LearningProfile(),
                                   dictionary: UserDictionary = UserDictionary(), usesContext: Bool = false,
                                   contextGeneration: UInt64 = 0,
                                   configurationGeneration: UInt64 = 0, now: Date = .now,
                                   applicationMemory: ApplicationMemorySnapshot = .empty,
                                   compositionLearningEnabled: Bool = false,
                                   punctuationCandidatesEnabled: Bool = false,
                                   pinyinCorrectionMode: CandidateEngine.PinyinCorrectionMode = .off,
                                   rerankingEnabled: Bool = false) {
        if self.compositionLearningEnabled != compositionLearningEnabled || self.languages != languages
            || self.contextGeneration != contextGeneration || self.dictionary != dictionary
            || self.configurationGeneration != configurationGeneration {
            compositionLearning.invalidate()
        }
        self.compositionLearningEnabled = compositionLearningEnabled
        let languagesChanged = self.languages != languages
        let contextChanged = self.contextGeneration != contextGeneration
        let expired = recentContext.map { now.timeIntervalSince($0.committedAt) >= Self.contextLifetime || now < $0.committedAt } ?? false
        if expired { recentContext = nil }
        guard self.languages != languages || self.learning != learning || self.dictionary != dictionary
                || self.usesContext != usesContext || contextChanged || expired
                || self.configurationGeneration != configurationGeneration
                || engine.punctuationCandidatesEnabled != punctuationCandidatesEnabled
                || engine.pinyinCorrectionMode != pinyinCorrectionMode
                || engine.rerankingEnabled != rerankingEnabled
                || self.applicationMemory != applicationMemory else { return }
        generationCache = nil
        self.languages = languages
        self.learning = learning
        self.dictionary = dictionary
        self.applicationMemory = applicationMemory
        self.usesContext = usesContext
        self.contextGeneration = contextGeneration
        self.configurationGeneration = configurationGeneration
        engine.punctuationCandidatesEnabled = punctuationCandidatesEnabled
        engine.pinyinCorrectionMode = pinyinCorrectionMode
        engine.rerankingEnabled = rerankingEnabled
        if !usesContext || languagesChanged || contextChanged { recentContext = nil }
        refresh(now: now)
    }

    public mutating func append(_ text: String, now: Date = .now) {
        guard !text.isEmpty else { return }
        if buffer.isEmpty { compositionLearning = CompositionLearning() }
        else { compositionLearning.edited() }
        let insertionEnd = cursorUTF16Offset + text.utf16.count
        let index = buffer.index(buffer.startIndex, offsetBy: cursor)
        buffer.insert(contentsOf: text, at: index)
        // Inserted scalars can join adjacent graphemes (accents, flags, emoji ZWJ sequences).
        // Place the caret at the next whole-character boundary, rather than counting fragments.
        cursor = 0
        var utf16Offset = 0
        for character in buffer {
            guard utf16Offset < insertionEnd else { break }
            utf16Offset += String(character).utf16.count
            cursor += 1
        }
        refresh(now: now)
    }

    public mutating func setPrecedingText(_ text: String?) {
        if let previous = precedingText, let text, previous.utf8.elementsEqual(text.utf8) { return }
        if precedingText == nil && text == nil { return }
        precedingText = text
        precedingTextCache = text.map { _ in precedingTextCache ?? PrecedingTextCache() }
        if !buffer.isEmpty { refresh() }
    }

    public mutating func deleteBackward() {
        compositionLearning.edited()
        guard cursor > 0 else { return }
        let index = buffer.index(buffer.startIndex, offsetBy: cursor - 1)
        buffer.remove(at: index)
        cursor -= 1
        refresh()
    }

    public mutating func deleteForward() {
        compositionLearning.edited()
        guard cursor < buffer.count else { return }
        buffer.remove(at: buffer.index(buffer.startIndex, offsetBy: cursor))
        refresh()
    }

    public mutating func moveCursor(by offset: Int) {
        cursor += max(-cursor, min(offset, buffer.count - cursor))
    }

    public mutating func moveToStart() { cursor = 0 }
    public mutating func moveToEnd() { cursor = buffer.count }

    @discardableResult
    public mutating func commit(_ candidate: InputCandidate? = nil) -> String {
        commitResult(candidate, reason: candidate == nil ? .literal : .explicitSelection).text
    }

    public mutating func commitResult(_ candidate: InputCandidate? = nil, reason: CommitReason, now: Date = .now) -> InputCommit {
        let validCandidate = candidate.flatMap { value -> InputCandidate? in
            guard let current = candidates.first(where: { $0.hasSameCommitValue(as: value) }) else { return nil }
            guard !current.requiresExplicitSelection || reason == .explicitSelection else { return nil }
            if let count = value.consumedInputCount, count <= 0 || count >= buffer.count { return nil }
            return current
        }
        return commitValidated(validCandidate, reason: validCandidate == nil ? .literal : reason, now: now)
    }

    private mutating func commitValidated(_ validCandidate: InputCandidate?, reason: CommitReason, now: Date) -> InputCommit {
        let count = validCandidate?.consumedInputCount ?? buffer.count
        let remaining = String(buffer.dropFirst(count))
        let remainingCursor = max(0, cursor - count)
        let result = InputCommit(input: String(buffer.prefix(count)), candidate: validCandidate,
                                 reason: validCandidate == nil ? .literal : reason, context: currentContext(now: now),
                                 remainingInput: remaining)
        let confirmedFragments = compositionLearning
        reset()
        compositionLearning = confirmedFragments
        if usesContext, reason.learningWeight > 0, let validCandidate,
           let context = CandidateContext(candidate: validCandidate) {
            recentContext = RecentContext(candidate: context, committedAt: now)
        }
        buffer = remaining
        cursor = min(remainingCursor, remaining.count)
        if !remaining.isEmpty { refresh(now: now) }
        return result
    }

    public mutating func reset() {
        endWordEditing()
        pendingCandidateRequest?.cancel()
        generationCache = nil
        compositionLearning = CompositionLearning()
        buffer = ""
        cursor = 0
        candidates = []
        pendingCandidateRequest = nil
        hasCandidatePreview = false
        recentContext = nil
        precedingText = nil
        precedingTextCache = nil
    }

    /// Detach transient caches without cancelling work or changing the composition.
    /// A pending request retains its own references until it finishes.
    public mutating func trimCaches() {
        generationCache = nil
        precedingTextCache = nil
        (applicationMemory.sentenceModel?.conversion ?? RustConversion.loaded)?.trimCaches()
    }

    /// Release a model version retained by an idle host session. The controller
    /// configures current preferences and model evidence before input resumes.
    public mutating func releaseInactiveResources() {
        guard buffer.isEmpty else { return }
        applicationMemory = .empty
        precedingText = nil
        precedingTextCache = nil
        generationCache = nil
    }

    public mutating func cancelCandidateGeneration() {
        endWordEditing()
        pendingCandidateRequest?.cancel()
        generationCache = nil
    }

    public mutating func resumeCandidateGeneration() {
        if pendingCandidateRequest?.isCancelled == true { refresh() }
    }

    public mutating func breakContext() {
        compositionLearning.invalidate()
        let hadContext = recentContext != nil
        guard hadContext else { return }
        recentContext = nil
        refresh()
    }

    /// Call only after a successful host insertion eligible for local learning.
    /// The returned value is learning evidence only, never another insertion/history event.
    public mutating func recordSuccessfulCommit(_ commit: InputCommit) -> InputCommit? {
        guard compositionLearningEnabled, buffer.utf8.elementsEqual(commit.remainingInput.utf8) else {
            compositionLearning.invalidate()
            return nil
        }
        return compositionLearning.record(commit)
    }

    public mutating func discardCompositionLearning() {
        compositionLearning.invalidate()
    }

    /// Inspect the lexical/preferences score plus coverage of the consumed spelling.
    public func presentationScore(for candidate: InputCandidate, now: Date = .now) -> Double {
        if let score = candidate.presentationScore { return score }
        let spelling = candidate.consumedInputCount.map { String(buffer.prefix($0)) } ?? buffer
        return learning.rankingScore(for: candidate, input: spelling, now: now, context: currentContext(now: now))
            + candidate.fieldContextAdjustment
            + CandidateScoring.inputCoverageBonus(for: candidate, spelling: spelling)
    }

    private func currentContext(now: Date = .now) -> CandidateContext? {
        guard usesContext, let recentContext, now >= recentContext.committedAt,
              now.timeIntervalSince(recentContext.committedAt) < Self.contextLifetime else { return nil }
        return recentContext.candidate
    }

    private mutating func refresh(now: Date = .now) {
        endWordEditing()
        pendingCandidateRequest?.cancel()
        guard !buffer.isEmpty else {
            generationCache = nil
            precedingText = nil
            precedingTextCache = nil
            candidates = []
            pendingCandidateRequest = nil
            hasCandidatePreview = false
            return
        }
        let cache = generationCache ?? CandidateGenerationCache()
        generationCache = cache
        let request = CandidateRequest(work: CandidateWork(cache: cache), input: buffer, languages: languages, engine: engine, learning: learning,
                                       dictionary: dictionary, now: now, context: currentContext(now: now),
                                       precedingText: precedingText,
                                       precedingTextCache: precedingTextCache,
                                       applicationMemory: applicationMemory)
        pendingCandidateRequest = request
        hasCandidatePreview = false
        if candidateGeneration == .synchronous {
            _ = accept(request.generate(), now: now)
        } else {
            // Old candidates must not be selected while new work is pending. Exact text remains available.
            candidates = [engine.literalCandidate(for: buffer)]
        }
    }

    @discardableResult
    public mutating func accept(_ result: CandidateResult, now: Date = .now) -> Bool {
        guard !result.isCancelled, pendingCandidateRequest?.isCancelled == false else { return false }
        guard pendingCandidateRequest?.id == result.requestID else { return false }
        if result.isPreview && hasCandidatePreview { return false }
        candidates = result.candidates
        hasCandidatePreview = result.isPreview
        if !result.isPreview {
            pendingCandidateRequest = nil
            if let tab = pendingWordTab, tab.requestID == result.requestID {
                pendingWordTab = nil
                let row = tab.candidateID.flatMap { id in candidates.first { $0.id == id } }
                    ?? (tab.candidateID == nil ? candidates.first : nil)
                if let row, beginWordEditing(row, backwards: tab.backwards), let edit = wordEditing {
                    let count = edit.blocks.count
                    let steps = tab.steps % count
                    for _ in 0..<abs(steps) { changeWord { $0.move(backwards: steps < 0) } }
                }
            }
        }
        return true
    }

    /// Resolve pending conversion for an explicit action.
    public mutating func resolveCandidates() {
        resumeCandidateGeneration()
        guard let request = pendingCandidateRequest else { return }
        // Keep the currently displayed choices actionable while final search runs on its worker.
        guard !hasCandidatePreview else { return }
        // An explicit action during startup can still commit the current literal.
        guard RustConversion.loaded != nil else { return }
        _ = accept(request.generate())
    }
}
