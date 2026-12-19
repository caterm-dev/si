import Foundation

@MainActor
enum SettingsPage: Hashable {
    case notes
    case quickCommands
    case wordEditing
    case typing
    case phrases
    case learning
    case appLearning
    case interface
    case punctuation
    case permissions
    case about

    static let groups: [(title: String, pages: [Self])] = [
        ("General Settings", [.interface, .punctuation]),
        ("Input", [.typing, .wordEditing, .quickCommands]),
        ("Personal Data", [.phrases, .learning, .appLearning, .notes]),
        ("System", [.permissions, .about])
    ]

    var title: String {
        switch self {
        case .notes: "Secure Notes"
        case .quickCommands: "Quick Commands"
        case .wordEditing: "Word Editing"
        case .typing: "Typing"
        case .phrases: "Personal Phrases"
        case .learning: "Personal Learning"
        case .appLearning: "App Learning"
        case .interface: "Appearance"
        case .punctuation: "Punctuation"
        case .permissions: "Experimental Permissions"
        case .about: "About SI"
        }
    }

    var sidebarTitle: String {
        switch self {
        case .permissions: "Permissions"
        default: title
        }
    }

    var icon: String {
        switch self {
        case .notes: "lock.doc"
        case .quickCommands: "terminal"
        case .wordEditing: "text.cursor"
        case .typing: "keyboard"
        case .phrases: "text.badge.plus"
        case .learning: "sparkles"
        case .appLearning: "app.connected.to.app.below.fill"
        case .interface: "paintbrush"
        case .punctuation: "curlybraces"
        case .permissions: "lock.shield"
        case .about: "info.circle"
        }
    }

    func matches(_ query: String) -> Bool {
        let keys = [title, sidebarTitle] + searchKeys
        return query.isEmpty || keys.contains {
            L10n.text($0).localizedStandardContains(query) || $0.localizedStandardContains(query)
        }
    }

    private var searchKeys: [String] {
        switch self {
        case .notes: ["Secure Notes"]
        case .quickCommands:
            QuickCommand.allCases.map(\.rawValue) + ["Insert the current local time (HH:mm:ss).", "Random password",
                "Password letters", "Include digits", "Include special symbols", "Tab"]
        case .wordEditing: ["Edit words with Tab", "Tab", "Shift-Tab"]
        case .typing:
            ["AI ranking",
             "Punctuation during composition",
             "English Mode", "English Mode by Application", "Configure Applications…", "Applications", "Terminal",
             "English Mode Shortcut", "Record Shortcut…", "Automatically Remember English Mode",
             "Accessibility", "Clear Remembered Input Areas…"] + PunctuationBehavior.allCases.map(\.displayName)
        case .phrases: ["Add Phrase…", "Edit", "Delete", "Delete All…", "Frequency", "user.silex"]
        case .learning: ["Manage Learning Data…", "Clear Personal Learning Data…"]
        case .appLearning: ["Applications", "Manage Applications…", "Enable App Learning", "Accessibility", "Saved App Data", "Clear All App Learning Data…"]
        case .interface: ["Display language", "Follow System", "English", "Chinese (Simplified)",
                          "Appearance", "Color scheme", "System", "Dark", "Light",
                          "Candidate window", "Font", "Font size", "Custom candidate colors", "Background",
                          "Text color", "Selection background", "Selected text", "Restore Candidate Defaults"]
        case .punctuation: ["Default punctuation", "Customize punctuation", "Chinese", "English",
                            "Restore Default Punctuation"] + PunctuationSymbol.allCases.map(\.displayName)
        case .permissions: ["Accessibility"]
        case .about: ["Software Updates", "Check for Updates…", "Version", "Keyboard Shortcuts", "GitHub"]
        }
    }
}
