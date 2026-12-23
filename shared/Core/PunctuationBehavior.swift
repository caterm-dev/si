public enum PunctuationBehavior: String, CaseIterable, Identifiable, Sendable {
    case smart
    case asTyped
    case confirmCandidate

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .smart: "Smart Confirmation"
        case .asTyped: "Keep Composing"
        case .confirmCandidate: "Confirm Candidate"
        }
    }
    public var explanation: String {
        switch self {
        case .smart:
            "Common punctuation confirms a whole Chinese or mixed candidate. Smart style uses the last character of the result. Periods and other non-confirming symbols stay editable. Unselected English completions and partial personal codes stay unconfirmed."
        case .asTyped:
            "Keep punctuation and symbols editable without confirming a candidate. Continue typing domains, email addresses and code. Tab commits the original spelling and passes through."
        case .confirmCandidate:
            "Optional: common punctuation and Tab confirm a whole Chinese or mixed candidate and keep punctuation unchanged. ASCII periods and non-confirming symbols stay editable in the composition. English words and partial personal codes are not confirmed unless actively selected."
        }
    }
}
