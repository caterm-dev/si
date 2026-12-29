/// A grouped-key hypothesis. `spelling` is one interpretation of key groups,
/// never a claim that those exact letters were explicitly typed.
public struct GroupedInputCandidate: Identifiable, Equatable, Sendable {
    public enum Language: UInt8, Sendable { case chinese = 1, english = 2, mixed = 3 }
    public let text: String
    public let spelling: String
    public let language: Language
    public let consumedKeyCount: Int
    public let score: Double
    public let lexicalTokenCount: Int
    /// Cached exact-byte identity, including language and the spelling boundary.
    public let id: [UInt8]

    init(text: String, spelling: String, language: Language, consumedKeyCount: Int, score: Double, lexicalTokenCount: Int) {
        self.text = text
        self.spelling = spelling
        self.language = language
        self.consumedKeyCount = consumedKeyCount
        self.score = score
        self.lexicalTokenCount = lexicalTokenCount
        id = Array("\(language.rawValue):\(consumedKeyCount):\(spelling.utf8.count):\(spelling)\(text)".utf8)
    }
}
