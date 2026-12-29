/// Shared by Settings, practice, Layout Lab and the keyboard extension.
enum KeyboardLayout: String, CaseIterable, Sendable {
    case standard, grouped

    var title: String { self == .standard ? "Standard QWERTY" : "Grouped QWERTY" }

    var rows: [[String]] {
        switch self {
        case .standard: ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { $0.map(String.init) }
        case .grouped: [["qw", "er", "ty", "ui", "op"], ["as", "df", "g", "hj", "kl"], ["zx", "cvb", "nm"]]
        }
    }
}
