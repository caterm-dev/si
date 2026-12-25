/// A keyboard-local symbol choice, independent of bilingual conversion and saved settings.
enum KeyboardSymbols: CaseIterable {
    case chinese, english

    var comma: String { self == .chinese ? "，" : "," }
    var period: String { self == .chinese ? "。" : "." }

    var numberRows: [String] {
        switch self {
        case .chinese: ["1234567890", "－、：；（）￥＆＠", "。，？！「」＿"]
        case .english: ["1234567890", "-/:;()$&@", ".,?!'\"_"]
        }
    }

    var symbolRows: [String] {
        switch self {
        case .chinese: ["【】｛｝＃％＾＊＋＝", "＼｜～《》｀￥＆＠", "。，？！『』、"]
        case .english: ["[]{}#%^*+=", "\\|~<>`$&@", ".,?!'\"/"]
        }
    }
}
