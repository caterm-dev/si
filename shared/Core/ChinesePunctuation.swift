/// Punctuation state belongs to one input client. Only matching styles are retained.
public struct ChinesePunctuation: Sendable {
    private static let chineseMarks = Set("，。、；：！？‘’“”（）【】《》〈〉「」『』〔〕〖〗［］｛｝…—·～﹏￥％＃＆＊＋－＝＠．／＼｜")
    private var pairs: [PunctuationSymbol: [PunctuationStyle]] = [:]

    public init() {}

    private static func smartStyle(before text: String?) -> PunctuationStyle {
        guard let last = text?.last, let scalar = last.unicodeScalars.first else { return .english }
        // Include compatibility ideographs, but exclude non-Han ideographic scripts.
        let han = scalar.properties.isUnifiedIdeograph || scalar == "〇"
            || (0xF900...0xFAFF).contains(scalar.value) || (0x2F800...0x2FA1F).contains(scalar.value)
        return han || chineseMarks.contains(last) ? .chinese : .english
    }

    /// Nil leaves the original key to the host, including English opening and closing marks.
    public mutating func replacement(for text: String, configuration: PunctuationConfiguration = .allChinese,
                                     before: String? = nil) -> String? {
        guard let symbol = PunctuationSymbol(rawValue: text) else { return nil }
        let configured = configuration.style(for: text)
        let smart = configuration.defaultStyle == .smart
        // Fixed English quotes pass through without advancing Chinese quote state.
        guard smart || configured == .chinese else { return nil }
        let openingStyle = pairs[symbol]?.popLast()
        let style = configured == .smart ? openingStyle ?? Self.smartStyle(before: before) : configured
        switch symbol {
        case .openingParenthesis where smart: remember(style, for: .closingParenthesis)
        case .openingBracket where smart: remember(style, for: .closingBracket)
        case .singleQuote, .doubleQuote:
            if openingStyle == nil { remember(style, for: symbol) }
        default: break
        }
        guard style == .chinese else { return nil }
        switch symbol {
        case .singleQuote: return openingStyle == nil ? "‘" : "’"
        case .doubleQuote: return openingStyle == nil ? "“" : "”"
        default: return symbol.chinese
        }
    }

    private mutating func remember(_ style: PunctuationStyle, for closer: PunctuationSymbol) {
        // Bound unmatched openers even if the host consumes or edits the closing marks.
        if pairs[closer]?.count == 32 { pairs[closer]?.removeFirst() }
        pairs[closer, default: []].append(style)
    }
}
