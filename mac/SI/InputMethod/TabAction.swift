import AppKit
#if SWIFT_PACKAGE
import SICore
#endif

/// One priority order for both Tab features. The controller validates the active
/// client and preview before dispatching, then executes exactly one action.
enum TabAction: Equatable {
    case previewCommand(QuickCommand)
    case commitCommand
    case editWord(backwards: Bool)
    case holdCandidates
    case ignoreRepeat

    static func isTab(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.keyCode == 48
            && event.modifierFlags.intersection([.command, .control, .option]).isEmpty
    }

    static func command(for candidate: InputCandidate?, input: String,
                        commands: QuickCommandConfiguration) -> QuickCommand? {
        guard let candidate, let command = commands.command(for: input), command.matches(candidate) else { return nil }
        return command
    }

    static func resolve(_ event: NSEvent, input: String, candidate: InputCandidate?,
                        commands: QuickCommandConfiguration,
                        hasCommandPreview: Bool, wordEditingEnabled: Bool,
                        candidatesVisible: Bool, secureInput: Bool) -> Self? {
        guard isTab(event), !secureInput else { return nil }
        let backwards = event.modifierFlags.contains(.shift)
        if !backwards, let command = command(for: candidate, input: input, commands: commands) {
            if event.isARepeat { return .ignoreRepeat }
            return hasCommandPreview ? .commitCommand : .previewCommand(command)
        }
        guard candidatesVisible else { return nil }
        if wordEditingEnabled && !input.isEmpty { return .editWord(backwards: backwards) }
        return .holdCandidates
    }
}
