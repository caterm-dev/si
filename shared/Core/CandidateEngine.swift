import Foundation

public struct CandidateEngine: Sendable {
    public static var precedingTextUTF16Limit: Int { RustConversion.precedingTextUTF16Limit }
    /// Open the bundled snapshots off the main actor before the first key.
    public static func prepareResources() async -> Bool {
        await Task.detached(priority: .userInitiated) { RustConversion.shared != nil }.value
    }

    /// Opt-in grouped-key query. At most three ASCII alternatives per key.
    /// Cancellation reaches the Rust worker; no user/host data is consulted.
    @concurrent public static func groupedCandidates(for groups: [String], includesPrefixes: Bool = false) async -> [GroupedInputCandidate] {
        guard !groups.isEmpty, groups.count <= 64,
              groups.allSatisfy({ (1...3).contains($0.utf8.count) && $0.utf8.allSatisfy { (97...122).contains($0 | 32) } }),
              !Task.isCancelled, let conversion = RustConversion.loaded else { return [] }
        let masks = groups.map { $0.utf8.reduce(UInt32(0)) { $0 | (UInt32(1) << UInt32(($1 | 32) - 97)) } }
        let uppercase = groups.enumerated().reduce(UInt64(0)) { bits, item in
            item.element.utf8.first.map { (65...90).contains($0) } == true ? bits | (UInt64(1) << item.offset) : bits
        }
        let work = CandidateWork(cache: CandidateGenerationCache())
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return [] }
            let rows = conversion.groupedCandidates(masks: masks, uppercase: uppercase, prefixes: includesPrefixes, work: work)
            return Task.isCancelled ? [] : rows
        } onCancel: { work.cancel() }
    }

    /// Tap-only continuations of committed text, separate from composition results.
    @concurrent public static func nextWords(after text: String) async -> [String] {
        guard !text.isEmpty, !Task.isCancelled, let conversion = RustConversion.shared,
              !Task.isCancelled else { return [] }
        return conversion.nextWords(after: text)
    }

    /// Start/release the Large AI ranking scorer in the background, after base resources open.
    public static func prepareRankingModel(enabled: Bool) {
        RustConversion.loaded?.prepareRankingModel(enabled: enabled)
    }
    public enum PinyinCorrectionMode: UInt8, CaseIterable, Sendable {
        case off, conservative, higherRecall
    }

    var pinyinCorrectionMode: PinyinCorrectionMode = .off
    var rerankingEnabled = false
    private let providers: [any CandidateProvider]?
    private let usesCoverageAdjustedOrder: Bool
    public var punctuationCandidatesEnabled: Bool
    public init(providers: [any CandidateProvider]? = nil, punctuationCandidatesEnabled: Bool = false,
                usesCoverageAdjustedOrder: Bool = true) {
        self.providers = providers
        self.punctuationCandidatesEnabled = punctuationCandidatesEnabled
        self.usesCoverageAdjustedOrder = usesCoverageAdjustedOrder
    }

    public func candidates(for input: String, languages: Set<InputLanguage>,
                           learning: LearningProfile = LearningProfile(), dictionary: UserDictionary = UserDictionary(),
                           now: Date = .now, context: CandidateContext? = nil,
                           includesConfirmationEvidence: Bool = false,
                           applicationMemory: ApplicationMemorySnapshot = .empty,
                           precedingText: String? = nil, precedingTextCache: PrecedingTextCache? = nil,
                           work: CandidateWork? = nil) -> [InputCandidate] {
        converted(input, languages: languages, learning: learning, dictionary: dictionary,
                  now: now, context: context, applicationMemory: applicationMemory, preview: false,
                  includesConfirmation: includesConfirmationEvidence, precedingText: precedingText,
                  precedingTextCache: precedingTextCache,
                  rerankingEnabled: rerankingEnabled, work: work)
    }


    func previewCandidates(for input: String, languages: Set<InputLanguage>, learning: LearningProfile,
                           dictionary: UserDictionary, now: Date, context: CandidateContext?,
                           applicationMemory: ApplicationMemorySnapshot = .empty,
                           precedingText: String? = nil, precedingTextCache: PrecedingTextCache? = nil,
                           work: CandidateWork? = nil) -> [InputCandidate] {
        return converted(input, languages: languages, learning: learning, dictionary: dictionary,
                         now: now, context: context, applicationMemory: applicationMemory, preview: true,
                         precedingText: precedingText, precedingTextCache: precedingTextCache, work: work)
    }

    private func converted(_ input: String, languages: Set<InputLanguage>, learning: LearningProfile,
                           dictionary: UserDictionary, now: Date, context: CandidateContext?,
                           applicationMemory: ApplicationMemorySnapshot, preview: Bool,
                           includesConfirmation: Bool = false, precedingText: String?,
                           precedingTextCache: PrecedingTextCache? = nil,
                           rerankingEnabled: Bool = false, work: CandidateWork? = nil) -> [InputCandidate] {
        guard !input.isEmpty, work?.isCancelled != true else { return [] }
        let generated: [InputCandidate]
        if let providers {
            let provided = preview ? [] : providers.filter { $0.requiredLanguages.isSubset(of: languages) }
                .flatMap { $0.candidates(for: input) }
            generated = provided + dictionary.candidates(for: input, languages: languages)
        } else {
            let rust = applicationMemory.sentenceModel?.conversion ?? RustConversion.shared
            generated = rust?.candidates(for: input, languages: languages, preview: preview,
                dictionary: dictionary, includesConfirmation: includesConfirmation, learning: learning, now: now,
                context: context, precedingText: precedingText, precedingTextCache: precedingTextCache,
                correctionMode: pinyinCorrectionMode,
                rerankingEnabled: rerankingEnabled, work: work)
                ?? dictionary.candidates(for: input, languages: languages)
        }
        var entries = generated
        if punctuationCandidatesEnabled, let punctuation = PunctuationCandidates.split(input),
           !PunctuationCandidates.hasRecognizedSuffix(punctuation.prefix) {
            let prefixes = punctuation.prefix.isEmpty
                ? [InputCandidate(text: "", language: nil, score: 0)]
                : converted(punctuation.prefix, languages: languages, learning: learning, dictionary: dictionary,
                            now: now, context: context, applicationMemory: applicationMemory, preview: preview,
                            precedingText: precedingText, precedingTextCache: precedingTextCache, work: work)
            entries += PunctuationCandidates.candidates(symbol: punctuation.symbol, prefixes: prefixes, languages: languages) {
                learning.rankingScore(for: $0, input: punctuation.prefix, now: now, context: context)
                    + $0.fieldContextAdjustment
            }
        }
        let known = Set(entries.lazy.map(\.id))
        entries += applicationMemory.vocabularyCandidates(for: input, languages: languages, now: now)
            .filter { !known.contains($0.id) }
        let preferredID = applicationMemory.preferredCandidateID(for: input, languages: languages)
        let inputCount = input.count
        let scored = entries.compactMap { candidate -> InputCandidate? in
            // Session spans count Characters; validate before slicing personal-preference input.
            if let consumed = candidate.consumedInputCount, consumed <= 0 || consumed >= inputCount { return nil }
            guard !candidate.isMixed || candidate.language == .simplifiedChinese else { return nil }
            let spelling = candidate.consumedInputCount.map { String(input.prefix($0)) } ?? input
            let statisticalScore = learning.rankingScore(for: candidate, input: spelling, now: now, context: context)
                + candidate.fieldContextAdjustment
            return candidate.withPresentationScore(0, remembered: candidate.id == preferredID,
                                                     statisticalScore: statisticalScore)
        }
        return RustCandidatePresentation.merge(scored + [literalCandidate(for: input)], input: input,
                                               languages: languages, coverageOrder: usesCoverageAdjustedOrder)
    }

    func literalCandidate(for input: String) -> InputCandidate {
        InputCandidate(text: input, language: nil, score: 0,
                       isPunctuation: punctuationCandidatesEnabled && PunctuationCandidates.split(input) != nil)
    }
}
