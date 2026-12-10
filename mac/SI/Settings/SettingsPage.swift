import Foundation

@MainActor
enum SettingsPage: Hashable {
    case typing
    case aiCompletion
    case phrases
    case learning
    case appLearning
    case inputHistory
    case interface
    case punctuation
    case permissions
    case about

    static let groups: [(title: String, pages: [Self])] = [
        ("General Settings", [.interface, .punctuation]),
        ("Input", [.typing, .aiCompletion]),
        ("Personal Data", [.phrases, .learning, .appLearning, .inputHistory]),
        ("System", [.permissions, .about])
    ]

    var title: String {
        switch self {
        case .typing: "Typing"
        case .aiCompletion: "AI Completion"
        case .phrases: "Personal Phrases"
        case .learning: "Personal Learning"
        case .appLearning: "App Learning"
        case .inputHistory: "Input History"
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
        case .typing: "keyboard"
        case .aiCompletion: "sparkles.rectangle.stack"
        case .phrases: "text.badge.plus"
        case .learning: "sparkles"
        case .appLearning: "app.connected.to.app.below.fill"
        case .inputHistory: "clock"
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
        case .typing:
            ["AI ranking",
             "Punctuation during composition",
             "English Mode", "English Mode by Application", "Configure Applications…", "Applications", "Terminal",
             "English Mode Shortcut", "Record Shortcut…", "Automatically Remember English Mode",
             "Accessibility", "Clear Remembered Input Areas…"] + PunctuationBehavior.allCases.map(\.displayName)
        case .aiCompletion: ["Enable AI Completion", "Codex CLI", "Claude Code", "OpenAI API Key", "Accessibility"]
        case .phrases: ["Add Phrase…", "Edit", "Delete", "Delete All…", "Frequency", "user.silex"]
        case .learning: ["Manage Learning Data…", "Clear Personal Learning Data…"]
        case .appLearning: ["Applications", "Manage Applications…", "Enable App Learning", "Accessibility", "Saved App Data", "Clear All App Learning Data…"]
        case .inputHistory: ["Save Input History", "Export Input History…", "Clear Input History…"]
        case .interface: ["Display language", "Follow System", "English", "Chinese (Simplified)",
                          "Appearance", "Color scheme", "System", "Dark", "Light",
                          "Candidate window", "Font", "Font size", "Custom candidate colors", "Background",
                          "Text color", "Selection background", "Selected text", "Restore Candidate Defaults"]
        case .punctuation: ["Default punctuation", "Customize punctuation", "Chinese", "English",
                            "Restore Default Punctuation"] + PunctuationSymbol.allCases.map(\.displayName)
        case .permissions: ["Accessibility", "Screen Recording"]
        case .about: ["Software Updates", "Check for Updates…", "Version", "Keyboard Shortcuts", "GitHub"]
        }
    }
}
