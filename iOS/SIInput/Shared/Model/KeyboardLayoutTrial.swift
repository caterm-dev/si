struct KeyboardLayoutTrial: Sendable {
    let target: String
    private(set) var groups: [String] = []
    var input: String { groups.map { $0.count == 1 ? $0 : "[\($0)]" }.joined() }
    var isUnambiguous: Bool { groups.allSatisfy { $0.count == 1 } }
    private(set) var selectedText: String?
    private(set) var selectedSpelling: String?
    private(set) var backspaces = 0
    private(set) var letterKeyPresses = 0
    private(set) var outputText: String?
    private var outputTarget: String?
    private(set) var startedAt: ContinuousClock.Instant?
    private(set) var finishedAt: ContinuousClock.Instant?

    var isFinished: Bool { finishedAt != nil }

    mutating func type(_ letter: Character, at time: ContinuousClock.Instant = .now) {
        type(String(letter), at: time)
    }

    mutating func type(_ group: String, at time: ContinuousClock.Instant = .now) {
        guard !isFinished, (1...3).contains(group.count), Set(group).count == group.count,
              group.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return }
        if startedAt == nil { startedAt = time }
        letterKeyPresses += 1
        guard groups.count < min(64, target.count + 32) else { return }
        groups.append(group)
        selectedText = nil
        selectedSpelling = nil
    }

    mutating func delete() {
        guard !isFinished, !groups.isEmpty else { return }
        groups.removeLast()
        backspaces += 1
        selectedText = nil
        selectedSpelling = nil
    }

    /// Real-keyboard measurements count action-level presses, not retained text
    /// or a chronological event log. Committed-text edits are scored on Finish.
    mutating func recordLetterPress(at time: ContinuousClock.Instant = .now) {
        guard !isFinished else { return }
        if startedAt == nil { startedAt = time }
        letterKeyPresses += 1
    }

    mutating func recordBackspace() {
        guard !isFinished, startedAt != nil else { return }
        backspaces += 1
    }

    mutating func select(text: String, spelling: String) {
        guard !isFinished, spelling.count == groups.count,
              zip(groups, spelling).allSatisfy({ $0.contains($1) }) else { return }
        selectedText = text
        selectedSpelling = spelling
    }

    mutating func finish(output: String? = nil, targetText: String? = nil, at time: ContinuousClock.Instant = .now) {
        guard let startedAt, !isFinished, time > startedAt else { return }
        finishedAt = time
        outputText = output
        outputTarget = targetText
    }

    var seconds: Double? {
        guard let startedAt, let finishedAt else { return nil }
        let components = startedAt.duration(to: finishedAt).components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    /// Letter-key actions per minute for real-keyboard trials; legacy fixtures
    /// without committed output retain their raw-spelling metric.
    var lettersPerMinute: Double? {
        guard let seconds, seconds > 0 else { return nil }
        return Double(outputText == nil ? groups.count : letterKeyPresses) * 60 / seconds
    }

    /// Remaining insertions, deletions or substitutions; this is not a touch-error rate.
    var remainingEdits: Int {
        let expected = Array(outputTarget ?? target)
        var previous = Array(0...expected.count)
        let choices = outputText.map { $0.map(String.init) }
            ?? selectedSpelling.map { $0.map(String.init) } ?? groups
        for (index, group) in choices.enumerated() {
            var current = [index + 1]
            for (column, targetLetter) in expected.enumerated() {
                current.append(min(current[column] + 1, previous[column + 1] + 1,
                                   previous[column] + (group.contains(targetLetter) ? 0 : 1)))
            }
            previous = current
        }
        return previous[expected.count]
    }
}
