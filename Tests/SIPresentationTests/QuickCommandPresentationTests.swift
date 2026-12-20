import AppKit
import Testing
import SICore
@testable import SIPresentation

@MainActor
struct QuickCommandPresentationTests {
    @Test func exactCommandLeadsEveryCandidateUpdateWithoutDroppingOtherChoices() {
        let commands = QuickCommandConfiguration()
        let first = InputCandidate(text: "其他", language: .simplifiedChinese, score: 100)
        let second = InputCandidate(text: "another", language: .english, score: 80)
        var selection = CandidateSelection()
        for command in QuickCommand.allCases {
            let input = command.rawValue
            let literal = InputCandidate(text: input, language: nil, score: 0)
            let prefix = InputCandidate(text: input, language: .english, score: 110, consumedInputCount: 1)
            let completion = InputCandidate(text: input, language: .english, score: 90, hasCompletion: true)
            for rows in [[literal], [first, literal], [prefix, first, completion, second, literal]] {
                selection.update(rows, quickCommand: commands.command(for: input))
                #expect(selection.candidates == [literal] + rows.dropLast())
                #expect(selection.selected == literal)
                #expect(selection.candidate(number: 1) == literal)
                #expect(selection.confirmationReason(for: literal) == .defaultAcceptance)
            }
            selection.setExpanded(true)
            #expect(selection.candidate(number: 2) == prefix)
            selection.navigate(.column(1))
            #expect(selection.selected == prefix)
            selection.setExpanded(false)
        }
    }

    @Test func disabledAndNonexactCommandsKeepNormalWindowOrder() {
        var commands = QuickCommandConfiguration()
        commands.passwordEnabled = false
        let first = InputCandidate(text: "原词", language: .simplifiedChinese, score: 100)
        var selection = CandidateSelection()
        for input in ["pwd", "PWD", "dat", "datex", "UUID", "uuid "] {
            let literal = InputCandidate(text: input, language: nil, score: 0)
            selection.update([first, literal], quickCommand: commands.command(for: input))
            #expect(selection.candidates == [first, literal])
            #expect(selection.selected == first)
        }
        commands.enabled = false
        let date = InputCandidate(text: "date", language: nil, score: 0)
        selection.update([first, date], quickCommand: commands.command(for: "date"))
        #expect(selection.selected == first)
    }

    @Test func onlyPasswordPreviewsExplainTheAutomaticSave() {
        let list = CandidateListView()
        list.showQuickCommand("Synthetic1!", isPassword: true)
        #expect(list.quickCommandResult == "Synthetic1!")
        #expect(list.quickCommandButton.toolTip != nil)
        list.showQuickCommand(nil)
        #expect(list.quickCommandButton.toolTip == nil)
        list.showQuickCommand("14:05:09")
        #expect(list.quickCommandButton.toolTip == nil)
    }

    @Test func previewAddsASecondRowWithoutChangingLexicalChoices() {
        let list = CandidateListView()
        var selection = CandidateSelection()
        selection.update([InputCandidate(text: "uuid", language: .english, score: 0)])
        list.render(selection)
        let original = list.rows.map(\.candidateID)
        let height = list.preferredSize.height
        list.showQuickCommand("00000000-0000-4000-8000-000000000000")
        list.render(selection)
        #expect(list.preferredSize.height > height)
        #expect(list.rows.map(\.candidateID) == original)
        list.frame.size = list.preferredSize
        list.layoutSubtreeIfNeeded()
        #expect(list.quickCommandButton.frame.maxY <= list.rows[0].frame.minY)
        #expect(!list.quickCommandButton.isHidden)
        list.showQuickCommand(nil)
        #expect(list.preferredSize.height == height)
        #expect(list.quickCommandButton.isHidden)
    }
}
