/// Direct punctuation output. Quote state belongs to one input client and is never persisted.
public struct ChinesePunctuation: Sendable {
    private var closesSingleQuote = false
    private var closesDoubleQuote = false

    public init() {}

    /// Each quote key inserts one mark, alternating opening and closing marks independently.
    public mutating func replacement(for text: String,
                                     configuration: PunctuationConfiguration = .allChinese) -> String? {
        guard configuration.style(for: text) == .chinese else { return nil }
        switch text {
        case "'":
            defer { closesSingleQuote.toggle() }
            return closesSingleQuote ? "’" : "‘"
        case "\"":
            defer { closesDoubleQuote.toggle() }
            return closesDoubleQuote ? "”" : "“"
        default:
            return PunctuationSymbol(rawValue: text)?.chinese
        }
    }
}
