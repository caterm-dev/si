/// Output preferences only; composition confirmation remains a separate policy.
public struct PunctuationConfiguration: Codable, Equatable, Sendable {
    public var defaultStyle: PunctuationStyle
    public var overrides: [PunctuationSymbol: PunctuationStyle]

    public init(defaultStyle: PunctuationStyle = .english,
                overrides: [PunctuationSymbol: PunctuationStyle] = [.comma: .chinese, .period: .chinese]) {
        self.defaultStyle = defaultStyle
        self.overrides = overrides
    }

    /// Retained for library callers that explicitly request traditional Chinese punctuation.
    public static let allChinese = Self(defaultStyle: .chinese, overrides: [:])

    public func style(for text: String) -> PunctuationStyle {
        guard let symbol = PunctuationSymbol(rawValue: text) else { return .english }
        return overrides[symbol] ?? defaultStyle
    }
}
