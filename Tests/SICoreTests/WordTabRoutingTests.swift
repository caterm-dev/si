import Testing
@testable import SICore

struct WordTabRoutingTests {
    private static let input = "anzhaozhegeshixianba"
    private struct Provider: CandidateProvider {
        let language = InputLanguage.simplifiedChinese
        func candidates(for input: String) -> [InputCandidate] {
            guard input == WordTabRoutingTests.input else { return [] }
            return [InputCandidate(text: "按照这个视线吧", language: language, score: 100)
                .withDisplaySourceBoundaries([2, 6, 9, 11, 14, 18, 20], wordEnds: [2, 4, 6, 7])]
        }
    }

    private func session() -> InputSession {
        var session = InputSession(engine: CandidateEngine(providers: [Provider()]), candidateGeneration: .deferred)
        session.append(Self.input)
        return session
    }

    @Test func immediateTabsWaitForFinalConversionAndKeepNavigation() throws {
        var session = session()
        let request = try #require(session.pendingCandidateRequest)
        let first = session.handleWordTab(candidate: session.candidates.first, backwards: false)
        let second = session.handleWordTab(candidate: session.candidates.first, backwards: false)
        let third = session.handleWordTab(candidate: session.candidates.first, backwards: false)
        #expect(first && second && third)
        #expect(session.buffer == Self.input && session.wordEditing == nil && !request.isCancelled)
        let accepted = session.accept(request.generate())
        #expect(accepted && session.wordEditing?.range == 4..<6)
        #expect(session.wordEditing?.spelling == "shixian")
        let backwards = session.handleWordTab(candidate: nil, backwards: true)
        #expect(backwards && session.wordEditing?.range == 2..<4)
    }

    @Test func literalPreviewDoesNotPreventEditingFinalCandidate() throws {
        var session = session()
        let request = try #require(session.pendingCandidateRequest)
        let preview = session.accept(request.generatePreview())
        #expect(preview && session.hasCandidatePreview && session.candidates.first?.isLiteral == true)
        let consumed = session.handleWordTab(candidate: session.candidates.first, backwards: true)
        #expect(consumed && session.buffer == Self.input)
        let accepted = session.accept(request.generate())
        #expect(accepted && session.wordEditing?.range == 6..<7)
    }

    @Test func unsupportedCandidatesConsumeTabWithoutCommittingOrEditing() throws {
        for input in ["unknown_identifier", "hello", "nihao"] {
            var session = InputSession(engine: CandidateEngine(providers: []))
            session.append(input)
            let rows = session.candidates
            for backwards in [false, true] {
                let consumed = session.handleWordTab(candidate: rows.first, backwards: backwards)
                #expect(consumed && session.buffer == input && session.candidates == rows)
                #expect(session.wordEditing == nil)
            }
        }
        var empty = InputSession()
        let consumed = empty.handleWordTab(candidate: nil, backwards: false)
        #expect(!consumed)
    }

    @Test func commandPreviewCannotBeOvertakenByPendingWordEditing() throws {
        var session = session()
        let request = try #require(session.pendingCandidateRequest)
        _ = session.handleWordTab(candidate: nil, backwards: false)
        session.endWordEditing() // The command handler takes exclusive presentation ownership.
        let accepted = session.accept(request.generate())
        #expect(accepted && session.wordEditing == nil && session.wordRequest == nil)
        #expect(session.buffer == Self.input)
    }

    @Test func anotherActionOrConfigurationChangeDiscardsPendingTab() throws {
        for action in ["cancel", "edit", "settings", "reset"] {
            var session = session()
            let request = try #require(session.pendingCandidateRequest)
            _ = session.handleWordTab(candidate: nil, backwards: false)
            switch action {
            case "cancel": session.cancelPendingWordTab()
            case "edit": session.append("a")
            case "settings": session.configure(languages: [.simplifiedChinese], configurationGeneration: 1)
            default: session.reset()
            }
            _ = session.accept(request.generate())
            #expect(session.wordEditing == nil)
        }
    }
}
