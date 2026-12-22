import Foundation
import Testing
@testable import SICore
@testable import SIPresentation

struct MarkedTextPresentationTests {
    @Test func leadingWholeHypothesisSuppliesSegmentationDespiteHigherRankedPrefixes() {
        let engine = CandidateEngine()
        for (input, expected, languages) in [
            ("chileme", "chi le me", Set([InputLanguage.simplifiedChinese])),
            ("iwanttobuild", "i want to build", Set([InputLanguage.english])),
        ] {
            let candidates = engine.candidates(for: input, languages: languages)
            let prefix = InputCandidate(text: "synthetic", language: .english, score: 100,
                                        consumedInputCount: 1)
            let display = MarkedTextPresentation(buffer: input, cursor: input.count, candidates: [prefix] + candidates)
            #expect(display.text == expected)
        }
    }

    @Test func chineseSyllablesAndEnglishWordsFollowDecoderSourceCuts() throws {
        let engine = CandidateEngine()
        for (input, output, expected, languages) in [
            ("chileme", "吃了么", "chi le me", Set([InputLanguage.simplifiedChinese])),
            ("NiHao", "你好", "Ni Hao", [.simplifiedChinese]),
            ("iwanttobuild", "I want to build", "i want to build", [.english]),
            ("helloworldzhongwen", "hello world 中文", "hello world zhong wen", Set(InputLanguage.allCases)),
        ] {
            let candidates = engine.candidates(for: input, languages: languages)
            let candidate = try #require(candidates.first { $0.text == output && !$0.isPartial })
            let display = MarkedTextPresentation(buffer: input, cursor: input.count, candidates: [candidate])
            #expect(display.text == expected)
            #expect(display.cursorUTF16Offset == expected.utf16.count)
            #expect(candidates.last?.text == input)
        }
    }

    @Test func sourceOnlySyllableCutsDoNotRequireOneHanCharacterPerSyllable() throws {
        let candidate = InputCandidate(text: "𰻞", language: .simplifiedChinese, score: 1)
            .withDisplaySourceBoundaries([2, 4])
        #expect(candidate.confirmationBoundaries.isEmpty)
        #expect(MarkedTextPresentation(buffer: "xian", cursor: 4, candidates: [candidate]).text == "xi an")
    }

    @Test func incompleteChineseSyllablesUseTypedCutsWithoutInventingConfirmationEvidence() throws {
        let candidate = try #require(CandidateEngine().candidates(for: "niha", languages: [.simplifiedChinese],
            includesConfirmationEvidence: true).first { $0.text == "你好" && $0.hasCompletion })
        #expect(candidate.confirmationBoundaries.isEmpty)
        #expect(MarkedTextPresentation(buffer: "niha", cursor: 4, candidates: [candidate]).text == "ni ha")
    }

    @Test func wholeCorrectionSegmentsTypedLettersWithoutChangingCommits() throws {
        var session = InputSession(engine: CandidateEngine(usesCoverageAdjustedOrder: false))
        session.configure(languages: Set(InputLanguage.allCases), pinyinCorrectionMode: .conservative)
        session.append("nihoa")
        let first = try #require(session.candidates.first { !$0.isPartial })
        try #require(first.isPinyinCorrection && first.text == "你好")
        session.moveCursor(by: -3)
        var state = MarkedTextState()
        let marked = state.presentation(buffer: session.buffer, cursor: session.cursor,
                                        candidates: session.candidates, isAwaitingCandidates: false)
        #expect(marked.text == "ni hoa")
        #expect(marked.cursorUTF16Offset == "ni ".utf16.count)
        #expect(session.commit() == "nihoa")

        session.append("nihoa")
        var selection = CandidateSelection()
        selection.update(session.candidates)
        let selected = try #require(selection.candidates.first { $0.isPinyinCorrection && $0.text == "你好" })
        let commit = session.commitResult(selected, reason: selection.confirmationReason(for: selected))
        #expect(commit.text == "你好")
        #expect(!commit.canLearn)
    }

    @Test func aliasesExplicitSeparatorsAndCaretUseExactOriginalSpelling() throws {
        for (input, expected, boundary) in [("lu:hao", "lu: hao", 3), ("LÜHao", "LÜ Hao", 2),
                                           ("lü'hao'", "lü'hao'", 3)] {
            let candidate = InputCandidate(text: "吕好", language: .simplifiedChinese, score: 1)
                .withDisplaySourceBoundaries([boundary, input.count])
            let display = MarkedTextPresentation(buffer: input, cursor: boundary, candidates: [candidate])
            #expect(display.text == expected)
            #expect(display.cursorUTF16Offset == boundary + (input.contains("'") ? 0 : 1))
        }
    }

    @Test func presentationSpacesNeverChangeEditingPrefixOrLiteralCommits() throws {
        var session = InputSession()
        session.configure(languages: [.simplifiedChinese])
        session.append("nihaopengyou")
        let display = MarkedTextPresentation(buffer: session.buffer, cursor: session.cursor, candidates: session.candidates)
        #expect(display.text == "ni hao peng you")
        session.moveCursor(by: -3)
        let middle = MarkedTextPresentation(buffer: session.buffer, cursor: session.cursor, candidates: session.candidates)
        #expect(middle.cursorUTF16Offset == session.cursorUTF16Offset + 3)
        session.deleteBackward()
        #expect(session.buffer == "nihaopenyou")

        session.reset()
        session.append("nihaopengyou")
        let prefix = try #require(session.candidates.first { $0.text == "你好" && $0.isPartial })
        let commit = session.commit(prefix)
        #expect(commit == "你好")
        #expect(session.buffer == "pengyou")
        #expect(MarkedTextPresentation(buffer: session.buffer, cursor: session.cursor,
                                       candidates: session.candidates).text == "peng you")
        let literal = session.commit()
        #expect(literal == "pengyou")
    }

    @Test func unknownDisabledAndUnicodeInputStayByteExact() {
        for input in ["Keep_Bytes", "e\u{301}👩‍💻", "", "ni'hao"] {
            let display = MarkedTextPresentation(buffer: input, cursor: input.count,
                candidates: CandidateEngine().candidates(for: input, languages: []))
            #expect(Array(display.text.utf8) == Array(input.utf8))
            #expect(display.cursorUTF16Offset == input.utf16.count)
        }
        let input = "e\u{301}👩‍💻z"
        let display = MarkedTextPresentation(buffer: input, cursor: 2, candidates: [])
        #expect(display.cursorUTF16Offset == "e\u{301}👩‍💻".utf16.count)
    }

    @Test func pendingEditsKeepDisplayCutsWithoutReusingStaleCandidates() throws {
        var session = InputSession(candidateGeneration: .deferred)
        session.configure(languages: [.simplifiedChinese])
        session.append("nihao")
        let old = try #require(session.pendingCandidateRequest)
        let accepted = session.accept(old.generate())
        #expect(accepted)
        var state = MarkedTextState()
        let segmented = state.presentation(buffer: session.buffer, cursor: session.cursor,
                                           candidates: session.candidates, isAwaitingCandidates: false)
        #expect(segmented.text == "ni hao")
        let sent = state.shouldSend(segmented.text, selection: NSRange(location: segmented.cursorUTF16Offset, length: 0))
        let repeated = state.shouldSend(segmented.text, selection: NSRange(location: segmented.cursorUTF16Offset, length: 0))
        #expect(sent && !repeated)
        session.append("x")
        let staleAccepted = session.accept(old.generate())
        #expect(!staleAccepted)
        let pending = state.presentation(buffer: session.buffer, cursor: session.cursor,
                                         candidates: session.candidates, isAwaitingCandidates: true)
        #expect(pending.text == "ni haox")
        #expect(pending.cursorUTF16Offset == "ni haox".utf16.count)
        #expect(session.candidates.allSatisfy { $0.isLiteral })
        let request = try #require(session.pendingCandidateRequest)
        let freshAccepted = session.accept(request.generate())
        #expect(freshAccepted)
        let fresh = state.presentation(buffer: session.buffer, cursor: session.cursor,
                                       candidates: session.candidates, isAwaitingCandidates: false)
        #expect(fresh.text == MarkedTextPresentation(buffer: session.buffer, cursor: session.cursor,
                                                    candidates: session.candidates).text)
        #expect(session.commit() == "nihaox")
        session.reset()
        state.reset()
        let cancelledAccepted = session.accept(old.generate())
        #expect(!cancelledAccepted)
        #expect(state.presentation(buffer: session.buffer, cursor: session.cursor,
                                   candidates: session.candidates, isAwaitingCandidates: true).text.isEmpty)
        #expect(state.presentation(buffer: "nihaox", cursor: 6, candidates: [],
                                   isAwaitingCandidates: true).text == "nihaox")
    }

    @Test func repeatedPendingTypingAndCaretMovesKeepExistingSpaces() {
        var state = MarkedTextState()
        let candidate = InputCandidate(text: "我是这个", language: .simplifiedChinese, score: 1)
            .withDisplaySourceBoundaries([2, 5, 8, 10])
        #expect(state.presentation(buffer: "woshizhege", cursor: 10, candidates: [candidate],
                                   isAwaitingCandidates: false).text == "wo shi zhe ge")
        for (input, expected) in [("woshizhegem", "wo shi zhe gem"), ("woshizhegema", "wo shi zhe gema"),
                                  ("woshizhegem", "wo shi zhe gem"), ("woshizhege", "wo shi zhe ge")] {
            let display = state.presentation(buffer: input, cursor: input.count, candidates: [], isAwaitingCandidates: true)
            #expect(display.text == expected)
            #expect(display.cursorUTF16Offset == expected.utf16.count)
        }
        let moved = state.presentation(buffer: "woshizhege", cursor: 5, candidates: [], isAwaitingCandidates: true)
        #expect(moved.text == "wo shi zhe ge")
        #expect(moved.cursorUTF16Offset == "wo shi ".utf16.count)
        let sent = state.shouldSend(moved.text, selection: NSRange(location: moved.cursorUTF16Offset, length: 0))
        let fresh = state.presentation(buffer: "woshizhege", cursor: 5, candidates: [candidate], isAwaitingCandidates: false)
        #expect(sent)
        let resent = state.shouldSend(fresh.text, selection: NSRange(location: fresh.cursorUTF16Offset, length: 0))
        #expect(!resent)
    }

    @Test func middleEditsRebaseUnaffectedCutsAndPreserveExactUnicodeAndSeparators() {
        let candidate = InputCandidate(text: "synthetic", language: .simplifiedChinese, score: 1)
        for (before, boundaries, after, expected, cursor, expectedCaret) in [
            ("nihaopengyou", [2, 5, 9], "nihaoxpengyou", "ni hao xpeng you", 6, 8),
            ("nihaopengyou", [2, 5, 9], "nipengyou", "ni peng you", 2, 3),
            ("lu:hao", [3], "lu:haox", "lu: haox", 3, 4),
            ("lü'hao", [3], "lü'haox", "lü'haox", 3, 3),
            ("👩‍💻nihao", [1, 3], "👩‍💻nihaox", "👩‍💻 ni haox", 3, "👩‍💻 ni ".utf16.count),
            ("éa", [1], "e\u{301}b", "e\u{301}b", 1, 2),
            ("nihao", [2], "n\u{301}ihao", "n\u{301}i hao", 2, 4),
        ] {
            var state = MarkedTextState()
            _ = state.presentation(buffer: before, cursor: before.count,
                candidates: [candidate.withDisplaySourceBoundaries(boundaries)], isAwaitingCandidates: false)
            let display = state.presentation(buffer: after, cursor: cursor, candidates: [], isAwaitingCandidates: true)
            #expect(display.text.utf8.elementsEqual(expected.utf8))
            #expect(display.cursorUTF16Offset == expectedCaret)
        }
    }

    @Test func freshResultsAndResetReplaceTransientSegmentation() {
        let candidate = InputCandidate(text: "synthetic", language: .simplifiedChinese, score: 1)
        var state = MarkedTextState()
        _ = state.presentation(buffer: "xian", cursor: 4,
            candidates: [candidate.withDisplaySourceBoundaries([2])], isAwaitingCandidates: false)
        #expect(state.presentation(buffer: "xian", cursor: 4, candidates: [],
                                   isAwaitingCandidates: true).text == "xi an")
        #expect(state.presentation(buffer: "xian", cursor: 4, candidates: [candidate],
                                   isAwaitingCandidates: false).text == "xian")
        _ = state.presentation(buffer: "nihaopengyou", cursor: 11,
            candidates: [candidate.withDisplaySourceBoundaries([2, 5, 9])], isAwaitingCandidates: false)
        state.reset(preservingCandidateStart: true)
        #expect(state.presentation(buffer: "pengyou", cursor: 7, candidates: [],
                                   isAwaitingCandidates: true).text == "pengyou")
        _ = state.presentation(buffer: "nihao", cursor: 5,
            candidates: [candidate.withDisplaySourceBoundaries([2])], isAwaitingCandidates: false)
        #expect(state.presentation(buffer: "nihao", cursor: 5, candidates: [],
                                   isAwaitingCandidates: false).text == "nihao")
        var otherClient = MarkedTextState()
        #expect(otherClient.presentation(buffer: "nihao", cursor: 5, candidates: [],
                                         isAwaitingCandidates: true).text == "nihao")
    }
}
