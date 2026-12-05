/// Supported punctuation inputs, independent of the chosen output style.
public enum PunctuationSymbol: String, CaseIterable, Codable, Identifiable, Sendable {
    case comma = ","
    case period = "."
    case slash = "/"
    case semicolon = ";"
    case colon = ":"
    case exclamation = "!"
    case question = "?"
    case singleQuote = "'"
    case doubleQuote = "\""
    case openingParenthesis = "("
    case closingParenthesis = ")"
    case openingBracket = "["
    case closingBracket = "]"

    public var id: String { rawValue }
    public var chinese: String {
        switch self {
        case .comma: "，"
        case .period: "。"
        case .slash: "、"
        case .semicolon: "；"
        case .colon: "："
        case .exclamation: "！"
        case .question: "？"
        case .singleQuote: "‘’"
        case .doubleQuote: "“”"
        case .openingParenthesis: "（"
        case .closingParenthesis: "）"
        case .openingBracket: "【"
        case .closingBracket: "】"
        }
    }

    public var displayName: String {
        switch self {
        case .comma: "Comma"
        case .period: "Period"
        case .slash: "Slash / enumeration comma"
        case .semicolon: "Semicolon"
        case .colon: "Colon"
        case .exclamation: "Exclamation mark"
        case .question: "Question mark"
        case .singleQuote: "Single quotes"
        case .doubleQuote: "Double quotes"
        case .openingParenthesis: "Opening parenthesis"
        case .closingParenthesis: "Closing parenthesis"
        case .openingBracket: "Opening bracket"
        case .closingBracket: "Closing bracket"
        }
    }
}
