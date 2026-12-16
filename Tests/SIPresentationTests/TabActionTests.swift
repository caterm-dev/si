import AppKit
import Testing
import SICore
@testable import SIPresentation

@MainActor
struct TabActionTests {
    private func literal(_ text: String) -> InputCandidate {
        InputCandidate(text: text, language: nil, score: 0)
    }

    @Test func tabFollowsTheHighlightedCandidateAtAnyPosition() throws {
        let tab = try event()
        for command in QuickCommand.allCases {
            let input = command.rawValue
            let other = InputCandidate(text: "其他", language: .simplifiedChinese, score: 80)
            let exact = InputCandidate(text: input, language: .english, score: 100)
            var selection = CandidateSelection()
            selection.update([other, exact, literal(input)], quickCommand: command)
            #expect(selection.candidates == [exact, other, literal(input)])
            func action(editing: Bool = true, preview: Bool = false) -> TabAction? {
                TabAction.resolve(tab, input: input, candidate: selection.selected, commands: .init(),
                    hasCommandPreview: preview, wordEditingEnabled: editing, candidatesVisible: true, secureInput: false)
            }
            #expect(action() == .previewCommand(command))
            selection.navigate(.column(1))
            #expect(selection.selected == other)
            #expect(action() == .editWord(backwards: false))
            #expect(action(preview: true) == .editWord(backwards: false))
            #expect(action(editing: false) == .holdCandidates)
            selection.navigate(.column(1))
            #expect(selection.selected?.text == input)
            #expect(action() == .previewCommand(command))
            #expect(action(preview: true) == .commitCommand)
        }
    }

    @Test func missingPartialAndCompletedCandidatesCannotTriggerCommands() throws {
        let tab = try event()
        let prefix = InputCandidate(text: "pwd", language: .english, score: 1, consumedInputCount: 2)
        let completion = InputCandidate(text: "date", language: .english, score: 1, hasCompletion: true)
        for (input, candidate) in [("pwd", nil as InputCandidate?), ("pwd", prefix), ("dat", completion),
                                   ("DATE", literal("date")), ("pwd", literal("uuid"))] {
            #expect(TabAction.resolve(tab, input: input, candidate: candidate, commands: .init(),
                hasCommandPreview: false, wordEditingEnabled: true, candidatesVisible: true,
                secureInput: false) == .editWord(backwards: false))
        }
    }

    @Test func commandsHavePriorityRegardlessOfWordEditingOrCandidateVisibility() throws {
        let tab = try event()
        for command in QuickCommand.allCases {
            for editing in [false, true] {
                for visible in [false, true] {
                    #expect(TabAction.resolve(tab, input: command.rawValue, candidate: literal(command.rawValue),
                        commands: .init(), hasCommandPreview: false,
                        wordEditingEnabled: editing, candidatesVisible: visible, secureInput: false) == .previewCommand(command))
                    #expect(TabAction.resolve(tab, input: command.rawValue, candidate: literal(command.rawValue),
                        commands: .init(), hasCommandPreview: true,
                        wordEditingEnabled: editing, candidatesVisible: visible, secureInput: false) == .commitCommand)
                }
            }
        }
    }

    @Test func shiftTabNeverConfirmsOrGeneratesACommand() throws {
        let backTab = try event(.shift)
        for preview in [false, true] {
            #expect(TabAction.resolve(backTab, input: "date", candidate: literal("date"),
                commands: .init(), hasCommandPreview: preview,
                wordEditingEnabled: true, candidatesVisible: true, secureInput: false) == .editWord(backwards: true))
            #expect(TabAction.resolve(backTab, input: "date", candidate: literal("date"),
                commands: .init(), hasCommandPreview: preview,
                wordEditingEnabled: false, candidatesVisible: true, secureInput: false) == .holdCandidates)
        }
    }

    @Test func disabledAndNonexactCommandsFallBackToWordEditing() throws {
        let tab = try event()
        var commands = QuickCommandConfiguration()
        commands.uuidEnabled = false
        #expect(TabAction.resolve(tab, input: "uuid", candidate: literal("uuid"),
            commands: commands, hasCommandPreview: false,
            wordEditingEnabled: true, candidatesVisible: true, secureInput: false) == .editWord(backwards: false))
        #expect(TabAction.resolve(tab, input: "date", candidate: literal("date"),
            commands: commands, hasCommandPreview: false,
            wordEditingEnabled: true, candidatesVisible: true, secureInput: false) == .previewCommand(.date))
        commands.enabled = false
        #expect(TabAction.resolve(tab, input: "date", candidate: literal("date"),
            commands: commands, hasCommandPreview: false,
            wordEditingEnabled: true, candidatesVisible: true, secureInput: false) == .editWord(backwards: false))
        for input in ["UUID", "uuidx", "pwd ", "anzhaozhegeshixianba"] {
            #expect(TabAction.resolve(tab, input: input, candidate: literal(input),
                commands: .init(), hasCommandPreview: false,
                wordEditingEnabled: true, candidatesVisible: true, secureInput: false) == .editWord(backwards: false))
        }
    }

    @Test func holdingTabCannotGenerateAgainOrConfirmThePreview() throws {
        let repeatTab = try event(repeating: true)
        for preview in [false, true] {
            #expect(TabAction.resolve(repeatTab, input: "pwd", candidate: literal("pwd"),
                commands: .init(), hasCommandPreview: preview,
                wordEditingEnabled: true, candidatesVisible: true, secureInput: false) == .ignoreRepeat)
        }
    }

    @Test func visibleWindowConsumesTabsAndHiddenWindowUsesNormalBoundaryHandling() throws {
        let tab = try event()
        for input in ["", "hello", "unknown_identifier", "nihao"] {
            #expect(TabAction.resolve(tab, input: input, candidate: literal(input),
                commands: .init(), hasCommandPreview: false,
                wordEditingEnabled: false, candidatesVisible: true, secureInput: false) == .holdCandidates)
            #expect(TabAction.resolve(tab, input: input, candidate: literal(input),
                commands: .init(), hasCommandPreview: false,
                wordEditingEnabled: true, candidatesVisible: false, secureInput: false) == nil)
        }
        for modifiers: NSEvent.ModifierFlags in [.control, .option, .command, [.control, .shift]] {
            #expect(TabAction.resolve(try event(modifiers), input: "uuid", candidate: literal("uuid"),
                commands: .init(), hasCommandPreview: true,
                wordEditingEnabled: true, candidatesVisible: true, secureInput: false) == nil)
        }
        #expect(TabAction.resolve(tab, input: "uuid", candidate: literal("uuid"),
            commands: .init(), hasCommandPreview: true,
            wordEditingEnabled: true, candidatesVisible: true, secureInput: true) == nil)
    }

    private func event(_ modifiers: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 1, windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
            isARepeat: repeating, keyCode: 48))
    }
}
