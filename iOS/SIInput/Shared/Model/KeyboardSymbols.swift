/// A keyboard-local symbol choice, independent of bilingual conversion and saved settings.
enum KeyboardSymbols: CaseIterable {
    case chinese, english

    var comma: String { self == .chinese ? "，" : "," }
    var period: String { self == .chinese ? "。" : "." }

    var numberRows: [[String]] {
        let rows = switch self {
        case .chinese: ["1234567890", "－、：；（）￥＆＠", "。，？！「」＿"]
        case .english: ["1234567890", "-/:;()$&@", ".,?!'\"_"]
        }
        var keys = rows.map { $0.map(String.init) }
        keys[1].append("...")
        return keys
    }

    var symbolRows: [[String]] {
        let rows = switch self {
        case .chinese: ["【】｛｝＃％＾＊＋＝", "＼｜～《》｀￥＆＠", "。，？！『』、"]
        case .english: ["[]{}#%^*+=", "\\|~<>`$&@", ".,?!'\"/"]
        }
        return rows.map { $0.map(String.init) }
    }
}
