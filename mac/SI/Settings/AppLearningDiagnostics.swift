import Foundation
#if SWIFT_PACKAGE
import SIStorage
#endif

/// Session totals and the most recent check only. Never retain app identities or text.
struct AppLearningDiagnostics {
    enum Outcome {
        case waiting, idle, unavailable, excluded, secure, obsolete, readFailed, empty, unchanged, noChinese, learned

        var message: String {
            switch self {
            case .waiting: "Waiting for the next check."
            case .idle: "No recent activity."
            case .unavailable: "No eligible foreground window was available."
            case .excluded: "The foreground app is excluded from learning."
            case .secure: "Secure input prevented sampling."
            case .obsolete: "The window or sampling conditions changed during the read."
            case .readFailed: "SI could not read the complete window through Accessibility."
            case .empty: "No readable text was found."
            case .unchanged: "No new paragraphs were found."
            case .noChinese: "No eligible Chinese words were found in the new text."
            case .learned: "Chinese word counts were updated."
            }
        }
    }

    private(set) var outcome: Outcome = .waiting
    private(set) var lastCheck: Date?
    private(set) var lastLearning: Date?
    private(set) var lastParagraphs: Int?
    private(set) var lastMatchedWords: Int?
    private(set) var checks = 0
    private(set) var reads = 0
    private(set) var readFailures = 0
    private(set) var exclusions = 0
    private(set) var noChinese = 0

    mutating func beginCheck() {
        checks += 1
        lastCheck = .now
    }

    mutating func skip(_ reason: Outcome) {
        outcome = reason
        if reason == .readFailed { readFailures += 1 }
        if reason == .excluded { exclusions += 1 }
    }

    mutating func record(_ observation: AppLearningStore.Observation, paragraphs: Int) {
        reads += 1
        lastParagraphs = paragraphs
        switch observation {
        case .unchanged:
            lastMatchedWords = 0
            outcome = paragraphs == 0 ? .empty : .unchanged
        case .published(let matches):
            lastMatchedWords = matches
            if matches > 0 {
                lastLearning = .now
                outcome = .learned
            } else {
                noChinese += 1
                outcome = .noChinese
            }
        }
    }
}
