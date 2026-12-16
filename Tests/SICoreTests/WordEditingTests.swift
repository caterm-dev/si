import Testing
@testable import SICore

struct WordEditingTests {
    @Test func actualSentenceAndStaleRequests() throws {
        for input in ["anzhaozhegeshixianba", "an'zhao'zhe'ge'shi'xian'ba"] {
            var session = InputSession(engine: CandidateEngine(usesCoverageAdjustedOrder: false))
            session.append(input)
            let row = try #require(session.candidates.first)
            let started = session.beginWordEditing(row, backwards: false)
            try #require(started)
            let old = try #require(session.wordRequest?.generate())
            #expect(session.wordEditing?.range == 0..<2)
            session.changeWord { $0.move(backwards: true) }
            #expect(session.wordEditing?.range == 6..<7)
            session.changeWord { $0.move(backwards: true) }
            #expect(session.wordEditing?.range == 4..<6)
            let rejectedOld = !session.acceptWords(old)
            #expect(rejectedOld)
            let current = try #require(session.wordRequest?.generate())
            let acceptedCurrent = session.acceptWords(current)
            #expect(acceptedCurrent)
            let edit = try #require(session.wordEditing)
            #expect(edit.choices.contains { $0.text == "实现" })
            let choice = try #require(edit.choices.firstIndex { $0.text != String(edit.characters[edit.range]) })
            session.changeWord { $0.choose(choice) }
            #expect(session.wordEditing?.range == 6..<7)
            #expect(session.buffer == input)
            let result = session.commitWords()
            let (commit, evidence) = try #require(result)
            #expect(commit.text == String(row.text.prefix(4)) + edit.choices[choice].text + String(row.text.suffix(1)))
            #expect(commit.input == input && !commit.canLearn)
            #expect(evidence.count == 1 && evidence.first?.input == edit.spelling)
            #expect(session.buffer.isEmpty && session.wordEditing == nil)
        }
    }

    @Test func joinAndSplitWithoutChangingOtherWords() throws {
        let row = InputCandidate(text: "按照这个是先吧", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([2, 6, 9, 11, 14, 18, 20], wordEnds: [2, 4, 5, 6, 7])
        var edit = try #require(WordEditing(input: "anzhaozhegeshixianba", candidate: row, backwards: false))
        edit.move(backwards: false)
        edit.move(backwards: false)
        #expect(edit.spelling == "shi")
        edit.resize(by: 1)
        #expect(edit.reading == "shi xian")
        let real = InputCandidate(text: "实现", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([3, 7], wordEnds: [2])
        edit.load([real, real])
        #expect(edit.choices.map(\.text) == ["是先", "实现"])
        edit.choose(1)
        #expect(edit.text == "按照这个实现吧")
        edit.move(backwards: true)
        #expect(edit.spelling == "shixian")
        edit.resize(by: -1)
        #expect(edit.spelling == "shi")
        edit.resize(by: -1)
        #expect(edit.range == 4..<5)
        edit.move(backwards: false)
        #expect(edit.spelling == "xian")
    }

    @Test func confirmingTheCurrentLastWordAcknowledgesWithoutLearningOrCommitting() throws {
        let sentence = InputCandidate(text: "我不知道", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([2, 4, 7, 10], wordEnds: [1, 2, 4])
        var edit = try #require(WordEditing(input: "wobuzhidao", candidate: sentence, backwards: true))
        let alternative = InputCandidate(text: "指导", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([3, 6], wordEnds: [2])
        edit.load([alternative])
        #expect(!edit.isCurrentWordConfirmed)
        edit.choose(0)
        #expect(edit.isCurrentWordConfirmed && edit.range == 2..<4)
        #expect(edit.text == "我不知道" && edit.evidence.isEmpty)
        edit.load([alternative]) // The asynchronous refresh must keep the acknowledgement.
        #expect(edit.isCurrentWordConfirmed)
        edit.move(backwards: true)
        #expect(!edit.isCurrentWordConfirmed && edit.confirmed(2..<4))
        edit.move(backwards: false)
        edit.load([alternative])
        edit.choose(1)
        #expect(edit.isCurrentWordConfirmed && edit.text == "我不指导")
        #expect(edit.evidence.count == 1 && edit.evidence.first?.input == "zhidao")
        edit.load([alternative])
        edit.choose(0)
        #expect(edit.evidence.count == 1) // Reconfirming does not add another correction.
    }

    @Test func cancelAndRejectUnalignedCandidates() throws {
        var session = InputSession()
        session.append("anzhaozhegeshixianba")
        let row = try #require(session.candidates.first)
        let started = session.beginWordEditing(row, backwards: true)
        try #require(started)
        let request = try #require(session.wordRequest)
        session.endWordEditing()
        #expect(request.isCancelled && session.candidates.first == row)
        let rejectedLiteral = !session.beginWordEditing(session.candidates.last!, backwards: false)
        #expect(rejectedLiteral)
        let restarted = session.beginWordEditing(row, backwards: false)
        try #require(restarted)
        session.deleteBackward()
        #expect(session.wordEditing == nil && session.wordRequest == nil)
        let literal = session.commit()
        #expect(literal == "anzhaozhegeshixianb")
    }
}
