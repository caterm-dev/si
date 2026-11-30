/// Identity is an ordinal within one kind of one retained snapshot, never a persistent word ID.
public struct AppLearningDataEntry: Identifiable, Sendable, Equatable {
    public let id: Int
    public let words: [UserLexiconEntry]
    public let count: UInt64
    public var text: String { words.map(\.text).joined(separator: " → ") }
    public var reading: String { words.map(\.reading).joined(separator: " · ") }
}
