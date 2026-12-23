public enum PunctuationStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case smart
    case english
    case chinese

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .smart: "Smart"
        case .english: "English"
        case .chinese: "Chinese"
        }
    }
}
