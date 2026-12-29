import Testing
import SICore
@testable import SIKeyboardModel

struct KeyboardLayoutTests {
    @Test func bothLayoutsContainEveryLetterExactlyOnce() {
        for layout in KeyboardLayout.allCases {
            let letters = layout.rows.flatMap { $0 }.joined()
            #expect(letters.sorted() == Array("abcdefghijklmnopqrstuvwxyz"))
            #expect(layout.rows.allSatisfy { $0.count <= 10 })
        }
        #expect(KeyboardLayout.grouped.rows == [
            ["qw", "er", "ty", "ui", "op"],
            ["as", "df", "g", "hj", "kl"],
            ["zx", "cvb", "nm"]
        ])
        #expect(KeyboardLayout.grouped.rows.flatMap { $0 }.count == 13)
    }

    @Test func timingStartsOnFirstLetterAndIncludesCorrections() {
        var trial = KeyboardLayoutTrial(target: "nihao")
        let start = ContinuousClock.now
        trial.finish(at: start)
        #expect(!trial.isFinished)
        #expect(trial.seconds == nil && trial.lettersPerMinute == nil)
        trial.type("N", at: start)
        trial.type(" ", at: start)
        #expect(trial.startedAt == nil)

        trial.type("n", at: start)
        trial.type("x", at: start.advanced(by: .seconds(1)))
        trial.delete()
        for letter in "ihao" { trial.type(letter, at: start.advanced(by: .seconds(2))) }
        trial.finish(at: start.advanced(by: .seconds(5)))
        #expect(trial.input == "nihao")
        #expect(trial.seconds == 5)
        #expect(trial.lettersPerMinute == 60)
        #expect(trial.backspaces == 1)
        #expect(trial.remainingEdits == 0)

        trial.delete()
        trial.type("a")
        trial.finish(at: start.advanced(by: .seconds(10)))
        #expect(trial.input == "nihao" && trial.backspaces == 1 && trial.seconds == 5)
    }

    @Test(arguments: [("niho", 1), ("nihaoo", 1), ("nixao", 1), ("nihoa", 2), ("", 5)])
    func finalEditsReportOmissionsInsertionsAndSubstitutions(input: String, edits: Int) {
        var trial = KeyboardLayoutTrial(target: "nihao")
        for letter in input { trial.type(letter) }
        #expect(trial.remainingEdits == edits)
    }

    @Test func trialInputIsBoundedAndEmptyDeleteDoesNotCount() {
        var trial = KeyboardLayoutTrial(target: "a")
        trial.delete()
        for _ in 0..<100 { trial.type("a") }
        #expect(trial.input.count == 33)
        #expect(trial.backspaces == 0)
    }

    @Test func samplesUseRawLowercasePinyinWithoutSpaces() {
        for sample in KeyboardLayoutSample.all {
            #expect(!sample.phrase.isEmpty && !sample.spelling.isEmpty)
            #expect(sample.spelling.allSatisfy { $0.isASCII && $0.isLowercase })
        }
    }

    @Test func groupedKeysPreserveAlternativesAndDeleteOnePress() {
        var trial = KeyboardLayoutTrial(target: "nihao")
        for group in ["nm", "ui", "hj", "as", "op"] { trial.type(group) }
        #expect(trial.groups.count == 5 && trial.remainingEdits == 0)
        #expect(trial.input == "[nm][ui][hj][as][op]")
        // Scoring may use the target; selection must validate the actual keys only.
        trial.select(text: "你好", spelling: "nihao")
        #expect(trial.selectedSpelling == "nihao")
        trial.select(text: "不好", spelling: "buhao")
        #expect(trial.selectedSpelling == "nihao")
        trial.select(text: "米号", spelling: "mihao")
        #expect(trial.selectedSpelling == "mihao" && trial.remainingEdits == 1)
        trial.delete()
        #expect(trial.groups == ["nm", "ui", "hj", "as"])
        #expect(trial.selectedSpelling == nil && trial.backspaces == 1)
    }

    @Test func tripleKeyAcceptsEveryLetterAndExactChoiceDisambiguates() {
        for letter in "cvb" {
            var trial = KeyboardLayoutTrial(target: String(letter))
            trial.type("cvb")
            #expect(trial.remainingEdits == 0)
            trial.delete()
            trial.type(String(letter))
            #expect(trial.isUnambiguous && trial.input == String(letter))
        }
    }

    @Test func groupedBridgeReturnsInterpretationsAndRejectsInvalidInput() async {
        #expect(await CandidateEngine.prepareResources())
        let groups = ["nm", "ui", "hj", "as", "op"]
        let rows = await CandidateEngine.groupedCandidates(for: groups)
        #expect(rows.contains { $0.text == "你好" && $0.spelling == "nihao" })
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(rows.allSatisfy { row in
            row.spelling.count == groups.count && zip(groups, row.spelling).allSatisfy { $0.contains($1) }
        })
        #expect(await CandidateEngine.groupedCandidates(for: ["!"]).isEmpty)
        #expect(await CandidateEngine.groupedCandidates(for: []).isEmpty)
        #expect(await CandidateEngine.groupedCandidates(for: Array(repeating: "qw", count: 65)).isEmpty)
        let cancelled = Task { await CandidateEngine.groupedCandidates(for: groups) }
        cancelled.cancel()
        #expect(await cancelled.value.isEmpty)
    }

    @Test func realKeyboardTrialMeasuresCommittedOutputAndAllDeleteActions() {
        var trial = KeyboardLayoutTrial(target: "nihao")
        let start = ContinuousClock.now
        trial.recordBackspace()
        trial.recordLetterPress(at: start)
        trial.recordBackspace()
        trial.recordBackspace()
        for _ in 0..<4 { trial.recordLetterPress(at: start) }
        trial.finish(output: "你号", targetText: "你好", at: start.advanced(by: .seconds(5)))
        #expect(trial.backspaces == 2 && trial.letterKeyPresses == 5)
        #expect(trial.lettersPerMinute == 60 && trial.remainingEdits == 1)
        #expect(trial.outputText == "你号" && trial.groups.isEmpty)
    }
}
