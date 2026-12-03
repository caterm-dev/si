/// Direct punctuation output. Quote state belongs to one input client and is never persisted.
public struct ChinesePunctuation: Sendable {
    private var closesSingleQuote = false
    private var closesDoubleQuote = false
    private static let symbols: [String: String] = [
        ",": "，", ".": "。", "/": "、", ";": "；", ":": "：", "!": "！", "?": "？",
        "(": "（", ")": "）", "[": "【", "]": "】",
    ]

    public init() {}

    /// Each quote key inserts one mark, alternating opening and closing marks independently.
    public mutating func replacement(for text: String) -> String? {
        switch text {
        case "'":
            defer { closesSingleQuote.toggle() }
            return closesSingleQuote ? "’" : "‘"
        case "\"":
            defer { closesDoubleQuote.toggle() }
            return closesDoubleQuote ? "”" : "“"
        default:
            return Self.symbols[text]
        }
    }
}
